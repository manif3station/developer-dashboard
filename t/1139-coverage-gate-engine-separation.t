#!/usr/bin/env perl

# t/1139-coverage-gate-engine-separation.t
#
# WHAT THIS PROVES
#   The coverage gate separates every test file that starts the GoRoutine
#   engine in-process into its uninstrumented suite - by detection, not by
#   a hand-kept name list alone - and its run output states which files
#   ran uninstrumented and that they contribute no coverage.
#
# WHY IT EXISTS
#   Issue 409. Under Devel::Cover, a test process that starts the engine
#   dies at the first engine start: Devel::Cover's CLONE hook refuses
#   interpreter clones and kills the process before it prints a plan.
#   Cover build 30 carried 48 such no-plan entries across the websocket,
#   goroutine and runtime families, so the gate graded nothing. The gate
#   already separated 8 named files, but the list names only the direct
#   goroutine files: a file that reaches the engine through the websocket
#   path - the shape of t/1043, the ticket's reproduction - stayed
#   instrumented and died. These pins stage a websocket-path file under
#   a novel name that stands on no list, so a list extension alone
#   cannot satisfy them; detection has to read the file's reach.
#
# The gate is exercised the t/151 way: the gate and its checker are
# copied into a throwaway repository holding two staged test files, and
# prove and cover are scripted stand-ins that record every invocation
# and the harness switches it carried. The staged files are never
# executed; their content is the detection input.
#
# The string-shape pins (PR 410, the t/251 adjudication) extend the
# file: a go marker inside a quoted string is parser input data, not
# an engine start, so a staged file whose only marker is quoted stays
# instrumented, and on the real tree t/251 itself returns to the
# instrumented suite while the true-positive set - the websocket and
# direct-load families, and the named floor including t/09, whose
# engine start is a source-string spawn no text marker can separate
# from inert mentions - is unmoved.
#
# The five-shape pins (PR 410, the second reviewer round) extend it
# again: a real engine call must still separate when it stands after
# an array-bound sigil, after a quote inside a regex token, inside
# double-quote interpolation, after an autoquoted hash key, or when
# its only reach is a two-level Local helper. And the real-tree block
# takes the serial lock t/148 and t/149 share, so t/149's probe file
# cannot move the real tree inside this block's fingerprint window.
#
# The round-3 pins (PR 410) add four more: a helper named only by
# its function call still resolves to its package; a literal brace
# inside an interpolation block is not a boundary; executable
# interpolation inside qq{...} is preserved as it is inside double
# quotes; and a genuine q literal after a do-block brace stays
# instrumented, because the after-brace exemption belongs to
# autoquoted hash keys only.
#
# The accepted-claims pins (PR 410, the Q contradiction round)
# add the last set: a heredoc opener counts only where it is
# lexically active - not inside a string, not in a trailing
# comment (a whole-line comment is already skipped, and stands
# here as a guard) - and a test file one directory down reaches
# the tree's t/lib/Local helpers just as one at the root does.
# The q{it's} pair completes the accepted set: an apostrophe
# inside a q literal in an interpolation block opens no quote
# state in the block scanner, and the same literal in plain
# code stands as the guard.
#
# The round-5 pins (PR 410) add the last pair: a method call
# inside an interpolation block is not a quote operator, arrow
# order matters; and a $# sigil before a heredoc opener is not
# a comment, so the opener scan keeps the opener and its body
# stays inert data.
#
# The plain-code arrow pair (PR 410, Daniel's flag) closes the
# set: the arrow exclusion belongs in the main string pass
# too, not only in the block scanner - a bare $o->q in plain
# code is a method call, and the parenthesised form stands as
# its guard.

use strict;
use warnings;

use Capture::Tiny qw(capture);
use Cwd           ();
use Fcntl         qw(:flock);
use File::Path    qw(make_path);
use File::Spec;
use File::Temp    qw(tempdir);
use FindBin       ();
use Test::More;

use lib File::Spec->catdir( $FindBin::Bin, 'lib' );
use Local::CoverageGate ();

my $ENTRY = File::Spec->catfile( $FindBin::Bin, 'lib', 'Local', 'CoverageGate.pm' );
my $CHECKER = File::Spec->catfile( $FindBin::Bin, 'lib', 'Local', 'CoverageChecker.pm' );

# Devel::Cover is an optional development tool, not a declared runtime
# dependency. Without it the gate takes a different and correct path, so
# this file's subject cannot be measured at all. The guard sits before
# any plan is declared, as in t/148 and t/151.
plan skip_all => 'Devel::Cover is not installed, so the coverage gate cannot be exercised'
  if !eval { require Devel::Cover::DB::IO; 1 };

plan skip_all => "coverage gate not found at $ENTRY" if !-f $ENTRY;

# The staged gate is spawned through a POSIX shell command (run_gate
# below), the same fixture limit t/151 names for its PATH-shim subtest,
# so these pins cannot run on Windows. The skip is whole-file and
# platform-only: on every other platform the separation assertions
# below run in full.
plan skip_all => 'the staged gate fixture builds a POSIX shell command'
  if $^O eq 'MSWin32';

my $CLEAN_REPORT = "File              stmt   bran   cond    sub  total\n"
  . "Total            100.0  100.0  100.0  100.0  100.0\n";

my $ENGINE_FILE = 't/9901-staged-websocket-engine.t';
my $PLAIN_FILE  = 't/9902-staged-plain.t';
my $QUOTED_FILE = 't/9903-staged-quoted-go.t';
my $HELPER_FILE = 't/9904-staged-multi-level-helper.t';
my $SIGIL_FILE  = 't/9905-staged-array-bound.t';
my $REGEX_FILE  = 't/9906-staged-regex-quote.t';
my $INTERP_FILE = 't/9907-staged-interpolation.t';
my $HASHKEY_FILE = 't/9908-staged-hash-key.t';
my $FUNCSEG_FILE = 't/9909-staged-helper-function-name.t';
my $LITBRACE_FILE = 't/9910-staged-literal-brace-interpolation.t';
my $DOQ_FILE     = 't/9911-staged-do-block-q.t';
my $QQINTERP_FILE = 't/9912-staged-qq-interpolation.t';
my $HDSTR_FILE   = 't/9913-staged-heredoc-in-string.t';
my $HDLATE_FILE  = 't/9914-staged-heredoc-late-terminator.t';
my $HDTRAIL_FILE = 't/9915-staged-heredoc-trailing-comment.t';
my $HDLINE_FILE  = 't/9916-staged-heredoc-comment-line.t';
my $SUBDIR_FILE  = 't/sub/9917-staged-subdir-helper.t';
my $QAPOS_FILE   = 't/9918-staged-q-apostrophe-interpolation.t';
my $QPLAIN_FILE  = 't/9919-staged-q-apostrophe-plain.t';
my $ARROWQ_FILE  = 't/9920-staged-method-arrow-q.t';
my $SIGHEREDOC_FILE = 't/9921-staged-sigil-heredoc.t';
my $ARROWPLAIN_FILE = 't/9922-staged-method-arrow-q-plain.t';
my $ARROWPARENS_FILE = 't/9923-staged-method-arrow-q-parens.t';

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

# Purpose: copy one file into the staged repository.
# Input: source and destination paths.
# Output: nothing; dies when it cannot.
sub copy_file {
    my ( $from, $to ) = @_;
    write_file( $to, slurp_file($from) );
    chmod 0755, $to;
    return;
}

# Purpose: build a throwaway repository that the gate accepts as its own
#          root, holding the gate, its checker, and the two staged tests.
# Input: nothing.
# Output: the staged repository path.
#
# The gate derives its repository from the location of its own file, so
# the copies live inside the sandbox, at t/lib/Local, three levels below
# the sandbox root, with the checker beside the gate. The staged engine
# file reaches the engine the websocket way - it requires
# Developer::Dashboard::WebSocket, which loads the GoRoutine engine -
# and its name stands on no separation list the gate keeps.
sub staged_repo {
    my $dir = tempdir( CLEANUP => 1 );
    make_path( File::Spec->catdir( $dir, 't', 'lib', 'Local' ) );
    make_path( File::Spec->catdir( $dir, 'lib' ) );
    copy_file( $ENTRY,   File::Spec->catfile( $dir, 't', 'lib', 'Local', 'CoverageGate.pm' ) );
    copy_file( $CHECKER, File::Spec->catfile( $dir, 't', 'lib', 'Local', 'CoverageChecker.pm' ) )
      if -f $CHECKER;

    write_file(
        File::Spec->catfile( $dir, $ENGINE_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \$loaded = eval { require Developer::Dashboard::WebSocket; 1 };\n"
          . "ok( \$loaded, 'the websocket module loads' );\ndone_testing();\n"
    );
    write_file(
        File::Spec->catfile( $dir, $PLAIN_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "ok( 1, 'a plain staged file with no engine reach' );\ndone_testing();\n"
    );
    write_file(
        File::Spec->catfile( $dir, $QUOTED_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \$parser_input = 'go sub { 1 };';\n"
          . "ok( \$parser_input, 'quoted go text is parser input data, not a call' );\ndone_testing();\n"
    );

    # The five adjudicated scanner shapes (PR 410). Each staged file
    # carries a real engine call in a shape the string-emptying pass
    # or the helper lookup loses today; each must classify as
    # engine-starting and separate.
    make_path( File::Spec->catdir( $dir, 't', 'lib', 'Local', 'Foo' ) );
    write_file(
        File::Spec->catfile( $dir, 't', 'lib', 'Local', 'Foo', 'Bar.pm' ),
        "package Local::Foo::Bar;\nuse strict;\nuse warnings;\n"
          . "require Developer::Dashboard::WebSocket;\n1;\n"
    );
    write_file(
        File::Spec->catfile( $dir, $HELPER_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\nuse Local::Foo::Bar;\n"
          . "ok( 1, 'the two-level helper loads' );\ndone_testing();\n"
    );
    write_file(
        File::Spec->catfile( $dir, $SIGIL_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \$last = \$#jobs; go sub {1};\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );
    write_file(
        File::Spec->catfile( $dir, $REGEX_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \$re = qr/'/;\n"
          . "go sub { 1 };\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );
    write_file(
        File::Spec->catfile( $dir, $INTERP_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \$s = \"\@\{[ go sub {1} ]}\";\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );
    write_file(
        File::Spec->catfile( $dir, $HASHKEY_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \$v = \$h{q}; go sub {1};\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );

    # The four round-3 shapes (PR 410). Three carry a real engine
    # call the scanner or the resolver loses today and must
    # separate; the do-block q literal is inert data that must stay
    # instrumented - the after-brace exemption must not widen past
    # autoquoted hash keys.
    write_file(
        File::Spec->catfile( $dir, 't', 'lib', 'Local', 'Probe.pm' ),
        "package Local::Probe;\nuse strict;\nuse warnings;\n"
          . "require Developer::Dashboard::WebSocket;\n1;\n"
    );
    write_file(
        File::Spec->catfile( $dir, $FUNCSEG_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "require 'Local/Probe.pm';\n"
          . "Local::Probe::start();\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );
    write_file(
        File::Spec->catfile( $dir, $LITBRACE_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \$s = \"\@\{[ '{' ]}\"; go sub {1};\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );
    write_file(
        File::Spec->catfile( $dir, $DOQ_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \$s = do {q/go sub {1}/};\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );
    write_file(
        File::Spec->catfile( $dir, $QQINTERP_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \$s = qq{\@\{[ go sub {1} ]}};\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );

    # The accepted-claims shapes (PR 410, the Q contradiction
    # round). A heredoc opener is only an opener where it is
    # lexically active: inside a string or a trailing comment it
    # is inert text, and the lines after it are code. A whole-line
    # comment is already skipped before the heredoc check - that
    # one is a guard, green today. And a test file one directory
    # down reaches the same t/lib/Local helpers as one at the
    # root: the helper directory belongs to the tree, not to the
    # file's own directory.
    write_file(
        File::Spec->catfile( $dir, $HDSTR_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \$s = \"<<END\";\n"
          . "go sub {1};\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );
    write_file(
        File::Spec->catfile( $dir, $HDLATE_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \$s = \"see <<EOT inside a string\";\n"
          . "go sub {1};\n"
          . "EOT\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );
    write_file(
        File::Spec->catfile( $dir, $HDTRAIL_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \$x = 1; # see <<END for the format\n"
          . "go sub {1};\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );
    write_file(
        File::Spec->catfile( $dir, $HDLINE_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "# see <<END for the format\n"
          . "go sub {1};\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );
    make_path( File::Spec->catdir( $dir, 't', 'sub' ) );
    write_file(
        File::Spec->catfile( $dir, 't', 'lib', 'Local', 'Deep.pm' ),
        "package Local::Deep;\nuse strict;\nuse warnings;\n"
          . "require Developer::Dashboard::WebSocket;\n1;\n"
    );
    write_file(
        File::Spec->catfile( $dir, $SUBDIR_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\nuse Local::Deep;\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );

    # The q{it's} pair (PR 410, CodeRabbit 4915353240): inside an
    # interpolation block the apostrophe in a q literal must not
    # open quote state in the block scanner; in plain code the
    # main pass already reads the q operator, and that one is the
    # guard, green today.
    write_file(
        File::Spec->catfile( $dir, $QAPOS_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \$s = \"\@\{[ q{it's} ]}\";\n"
          . "go sub {1};\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );
    write_file(
        File::Spec->catfile( $dir, $QPLAIN_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \$x = q{it's}; go sub {1};\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );

    # The round-5 pair (PR 410, CodeRabbit Minors 4915668881 and
    # 4915668907, both accepted): a method call $o->q inside an
    # interpolation block is not a quote operator, and a $# sigil
    # before a genuine heredoc opener is not a comment, so the
    # opener counts and its inert body stays data.
    write_file(
        File::Spec->catfile( $dir, $ARROWQ_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \$s = \"\@\{[ \$o->q ]}\";\n"
          . "go sub {1};\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );
    write_file(
        File::Spec->catfile( $dir, $SIGHEREDOC_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \@jobs;\n"
          . "my \$last = \$#jobs; my \$s = <<'END';\n"
          . "go sub {1};\n"
          . "END\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );

    # The plain-code arrow pair (PR 410, Daniel's flag, staged by
    # Lena): the main string pass carries no arrow exclusion, so
    # a bare method call on q in plain code is read as a quote
    # operator whose delimiter is the next character. With
    # parentheses the misread consumes only the parens - that
    # one is the guard, green today.
    write_file(
        File::Spec->catfile( $dir, $ARROWPLAIN_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \$v = \$o->q; go sub {1};\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );
    write_file(
        File::Spec->catfile( $dir, $ARROWPARENS_FILE ),
        "use strict;\nuse warnings;\nuse Test::More;\n"
          . "my \$v = \$o->q(); go sub {1};\n"
          . "ok( 1, 'staged' );\ndone_testing();\n"
    );

    return $dir;
}

my $STUB_TEMPLATE = <<'PERL';
#!/usr/bin/env perl
use strict;
use warnings;

use FindBin ();

# The stub derives its directory from its own location at
# runtime: the directory path is never inserted into this
# source, so a path carrying an apostrophe (or any other
# character a quoted literal would trip on) cannot break the
# generated stub (PR 410, CodeRabbit 4916245613).
my $root = $FindBin::Bin;
my $name = '__STUB_NAME__';

open my $log, '>>', "$root/invocations.log" or die "stub cannot log: $!";
printf {$log} "%s\t%s\t%s\n",
    $name,
    defined $ENV{HARNESS_PERL_SWITCHES} ? $ENV{HARNESS_PERL_SWITCHES} : '(unset)',
    join ' ', @ARGV;
close $log or die "stub cannot close its log: $!";

if ( $name eq 'prove' ) {
    print "stub prove ran the suite\n";
    exit 0;
}

exit 0 if grep { $_ eq '-delete' } @ARGV;

open my $report, '<', "$root/report.out" or die "stub cannot read report: $!";
print do { local $/; <$report> };
close $report;
exit 0;
PERL

# Purpose: build a throwaway PATH directory holding scripted cover and
#          prove stand-ins, so the chain can be exercised without a real
#          Devel::Cover run over the staged files.
# Input: nothing.
# Output: a hash reference carrying the stub directory and its log path.
sub build_stub_path {
    my $dir = tempdir( CLEANUP => 1 );
    write_file( File::Spec->catfile( $dir, 'report.out' ), $CLEAN_REPORT );
    for my $name (qw(cover prove)) {
        my $body = $STUB_TEMPLATE;
        $body =~ s/__STUB_NAME__/$name/g;
        my $path = File::Spec->catfile( $dir, $name );
        write_file( $path, $body );
        chmod 0755, $path or die "cannot make $path executable: $!";
    }
    return { dir => $dir, log => File::Spec->catfile( $dir, 'invocations.log' ) };
}

# Purpose: run the staged gate over the two staged test files and capture
#          what it said, through the test perl as t/151 pins.
# Input: the staged repository and the stub hash reference.
# Output: a hash reference of exit status and combined output text.
#
# HARNESS_ACTIVE marks the run as the test fixture it is, so the gate
# takes no host lock; the suite lock is likewise pointed at the sandbox.
sub run_gate {
    my ( $dir, $stub ) = @_;
    my $tlib = File::Spec->catdir( $dir, 't', 'lib' );
    my $out  = File::Spec->catfile( $dir, 'gate.out' );

    my $shell_quote = sub {
        my ($value) = @_;
        $value =~ s/'/'\\''/g;
        return "'$value'";
    };
    my @cmd = (
        $^X, "-I$tlib", '-MLocal::CoverageGate', '-e',
        'exit Local::CoverageGate::main(@ARGV)', '--',
        '--database', File::Spec->catdir( $dir, 'cover_db' ),
        $ENGINE_FILE, $PLAIN_FILE, $QUOTED_FILE,
        $HELPER_FILE, $SIGIL_FILE, $REGEX_FILE, $INTERP_FILE, $HASHKEY_FILE,
        $FUNCSEG_FILE, $LITBRACE_FILE, $DOQ_FILE, $QQINTERP_FILE,
        $HDSTR_FILE, $HDLATE_FILE, $HDTRAIL_FILE, $HDLINE_FILE, $SUBDIR_FILE,
        $QAPOS_FILE, $QPLAIN_FILE,
        $ARROWQ_FILE, $SIGHEREDOC_FILE,
        $ARROWPLAIN_FILE, $ARROWPARENS_FILE,
    );
    my $shell = join( ' ', map { $shell_quote->($_) } @cmd )
      . ' >' . $shell_quote->($out) . ' 2>&1';

    my $status;
    {
        local $ENV{PATH} = $stub->{dir} . ':' . $ENV{PATH};
        local $ENV{HARNESS_ACTIVE} = 1;
        local $ENV{DD_SUITE_LOCK}  = File::Spec->catfile( $dir, 'suite.lock' );
        local $ENV{HARNESS_PERL_SWITCHES};
        local $ENV{PERL5OPT};
        delete $ENV{HARNESS_PERL_SWITCHES};
        delete $ENV{PERL5OPT};
        $status = system($shell);
    }
    return { status => $status >> 8, text => slurp_file($out) };
}

# Purpose: read back every prove invocation the chain actually ran.
# Input: the stub hash reference.
# Output: a list of hash references with the harness switches each prove
#         invocation carried and the argument string it was given.
sub prove_invocations {
    my ($stub) = @_;
    my @rows;
    for my $line ( grep { length } split /\n/, slurp_file( $stub->{log} ) ) {
        my ( $name, $switches, $arguments ) = split /\t/, $line, 3;
        next if $name ne 'prove';
        push @rows, {
            harness_switches => $switches,
            arguments        => defined $arguments ? $arguments : '',
        };
    }
    return @rows;
}

{
    my $repo = staged_repo();
    my $stub = build_stub_path();
    my $run  = run_gate( $repo, $stub );

    is( $run->{status}, 0, 'the gate grades the staged tree cleanly' );

    my @prove = prove_invocations($stub);
    my ($instrumented) = grep { $_->{harness_switches} =~ /Devel::Cover/ } @prove;
    my ($uninstrumented) = grep { $_->{harness_switches} eq '(unset)' } @prove;

    ok( $instrumented, 'an instrumented suite ran under Devel::Cover' );
    ok( $uninstrumented,
        'an uninstrumented suite ran beside it, for the files the engine would kill under instrumentation' );

    like( $uninstrumented ? $uninstrumented->{arguments} : '', qr/\Q$ENGINE_FILE\E/,
        'the websocket-path engine file, under a name on no list, is separated into the uninstrumented suite' );
    unlike( $instrumented ? $instrumented->{arguments} : '', qr/\Q$ENGINE_FILE\E/,
        'the websocket-path engine file does not run under Devel::Cover, where its first engine start would kill it' );

    like( $instrumented ? $instrumented->{arguments} : '', qr/\Q$PLAIN_FILE\E/,
        'a file with no engine reach stays in the instrumented suite' );
    unlike( $uninstrumented ? $uninstrumented->{arguments} : '', qr/\Q$PLAIN_FILE\E/,
        'a file with no engine reach is not separated out of the instrumented suite' );

    my ($basis_line) = grep { /\Q$ENGINE_FILE\E/ && /(?:uninstrumented|native-thread)/ }
      split /\n/, $run->{text};
    ok( $basis_line, 'the run output names the websocket-path file in its uninstrumented set' );
    like( $run->{text}, qr/contributes no coverage/,
        'the run output states that the uninstrumented files contribute no coverage' );

    like( $instrumented ? $instrumented->{arguments} : '', qr/\Q$QUOTED_FILE\E/,
        'a file whose only go marker sits inside a quoted string stays in the instrumented suite' );
    unlike( $uninstrumented ? $uninstrumented->{arguments} : '', qr/\Q$QUOTED_FILE\E/,
        'quoted go text is parser input data, not an engine start, so the file is not separated' );

    # The five adjudicated shapes: each carries a real engine call the
    # scanner or the helper lookup loses today, so each must separate.
    my %shape = (
        $HELPER_FILE  => 'an engine reach through a two-level Local helper (Local::Foo::Bar) separates',
        $SIGIL_FILE   => 'a go call after an array-bound sigil separates: the sigil is not a comment opener',
        $REGEX_FILE   => 'a go call after a quote inside a regex token separates: the quote opens no string',
        $INTERP_FILE  => 'a go call inside double-quote interpolation separates: interpolation is executable',
        $HASHKEY_FILE => 'a go call after an autoquoted hash key separates: the key is not a quote operator',
    );
    for my $file ( sort keys %shape ) {
        like( $uninstrumented ? $uninstrumented->{arguments} : '', qr/\Q$file\E/,
            $shape{$file} );
        unlike( $instrumented ? $instrumented->{arguments} : '', qr/\Q$file\E/,
            "$shape{$file}, and it does not run under Devel::Cover" );
    }

    # The round-3 shapes: three more real calls that must separate,
    # and one inert literal that must not.
    my %round3 = (
        $FUNCSEG_FILE  => 'an engine reach through a helper named only by its function call separates: the function segment is not part of the package',
        $LITBRACE_FILE => 'a go call after an interpolation holding a literal brace separates: the quoted brace is not a block boundary',
        $QQINTERP_FILE => 'a go call inside qq interpolation separates: qq interpolation is executable, as double-quote interpolation is',
    );
    for my $file ( sort keys %round3 ) {
        like( $uninstrumented ? $uninstrumented->{arguments} : '', qr/\Q$file\E/,
            $round3{$file} );
        unlike( $instrumented ? $instrumented->{arguments} : '', qr/\Q$file\E/,
            "$round3{$file}, and it does not run under Devel::Cover" );
    }
    like( $instrumented ? $instrumented->{arguments} : '', qr/\Q$DOQ_FILE\E/,
        'a q literal right after a do-block brace stays in the instrumented suite: its go text is inert data' );
    unlike( $uninstrumented ? $uninstrumented->{arguments} : '', qr/\Q$DOQ_FILE\E/,
        'the after-brace exemption covers autoquoted hash keys only, so the do-block literal is not separated' );

    # The accepted-claims shapes: a heredoc opener inside a string
    # or a trailing comment is inert, so the go call after it is
    # code and separates; the whole-line comment already separates
    # today and stands as the guard the fix must not break; and a
    # file one directory down reaches the tree's helpers.
    my %claims = (
        $HDSTR_FILE   => 'a go call after a heredoc token inside a string separates: the token is inert string content, not an opener',
        $HDLATE_FILE  => 'a go call between a string-held heredoc token and its terminator line separates: the lines were never heredoc body',
        $HDTRAIL_FILE => 'a go call after a heredoc token in a trailing comment separates: the token is comment text, not an opener',
        $HDLINE_FILE  => 'a go call after a heredoc token in a whole-line comment separates: comment lines are skipped before the heredoc check',
        $SUBDIR_FILE  => 'an engine reach through a helper separates for a test file one directory down: the helper directory belongs to the tree',
    );
    for my $file ( sort keys %claims ) {
        like( $uninstrumented ? $uninstrumented->{arguments} : '', qr/\Q$file\E/,
            $claims{$file} );
        unlike( $instrumented ? $instrumented->{arguments} : '', qr/\Q$file\E/,
            "$claims{$file}, and it does not run under Devel::Cover" );
    }

    my %qapos = (
        $QAPOS_FILE  => 'a go call after an interpolation block holding q{it\'s} separates: the apostrophe inside a q literal opens no quote state in the block scanner',
        $QPLAIN_FILE => 'a go call after q{it\'s} in plain code separates: the main pass reads the q operator',
    );
    for my $file ( sort keys %qapos ) {
        like( $uninstrumented ? $uninstrumented->{arguments} : '', qr/\Q$file\E/,
            $qapos{$file} );
        unlike( $instrumented ? $instrumented->{arguments} : '', qr/\Q$file\E/,
            "$qapos{$file}, and it does not run under Devel::Cover" );
    }

    like( $uninstrumented ? $uninstrumented->{arguments} : '', qr/\Q$ARROWQ_FILE\E/,
        'a go call after an interpolation block holding a method call separates: $o->q is a method call, not a quote operator' );
    unlike( $instrumented ? $instrumented->{arguments} : '', qr/\Q$ARROWQ_FILE\E/,
        'a go call after an interpolation block holding a method call separates, and it does not run under Devel::Cover' );
    like( $instrumented ? $instrumented->{arguments} : '', qr/\Q$SIGHEREDOC_FILE\E/,
        'a heredoc body stays inert when a $# sigil precedes its opener on the line: the sigil is not a comment, so the opener counts' );
    unlike( $uninstrumented ? $uninstrumented->{arguments} : '', qr/\Q$SIGHEREDOC_FILE\E/,
        'the $# sigil does not truncate the opener scan, so the inert heredoc body is not separated' );

    my %arrowplain = (
        $ARROWPLAIN_FILE  => 'a go call after a bare method call on q in plain code separates: $o->q is a method call in every scanner, not a quote operator',
        $ARROWPARENS_FILE => 'a go call after a method call on q with parentheses separates: the call is code, and its parentheses are not a literal',
    );
    for my $file ( sort keys %arrowplain ) {
        like( $uninstrumented ? $uninstrumented->{arguments} : '', qr/\Q$file\E/,
            $arrowplain{$file} );
        unlike( $instrumented ? $instrumented->{arguments} : '', qr/\Q$file\E/,
            "$arrowplain{$file}, and it does not run under Devel::Cover" );
    }
}

# Purpose: run the real tree's gate in-process over named real files,
#          against a stub PATH, in the t/148 shape.
# Input: the stub hash reference, then the gate's argument list.
# Output: the gate's exit status and its combined output.
sub run_real_gate {
    my ( $stub, @args ) = @_;

    unshift @args, '--database', File::Spec->catdir( $stub->{dir}, 'cover_db' )
      if !grep { $_ eq '--database' } @args;

    my ( $stdout, $stderr, $status ) = capture {
        local $ENV{PATH} = $stub->{dir} . ':' . $ENV{PATH};
        local $ENV{PERL5OPT};
        local $ENV{HARNESS_PERL_SWITCHES};
        delete $ENV{PERL5OPT};
        delete $ENV{HARNESS_PERL_SWITCHES};
        return Local::CoverageGate::main(@args);
    };

    return ( $status, $stdout . $stderr );
}

# The stub-builder pin (PR 410, CodeRabbit 4916245613): the stub
# directory path must never reach the generated source, because a
# path carrying an apostrophe - an ordinary TMPDIR on some
# machines - terminates the template's single-quoted literal
# early and the generated stub does not compile. Staged by
# building the stubs under an apostrophe path and running one.
{
    my $apos_base = tempdir( CLEANUP => 1 );
    my $apos_tmp  = File::Spec->catdir( $apos_base, "stub's" );
    make_path($apos_tmp);
    local $ENV{TMPDIR} = $apos_tmp;
    my $stub = build_stub_path();
    like( $stub->{dir}, qr/stub's/,
        'the stub directory sits under the apostrophe path' );
    my ( $stdout, $stderr ) = capture {
        system( $^X, File::Spec->catfile( $stub->{dir}, 'prove' ) );
    };
    my $status = $? >> 8;
    is( $status, 0, 'a stub built under an apostrophe path compiles and runs' );
    like( $stdout, qr/stub prove ran the suite/,
        'the apostrophe-path stub produces its output' );
    ok( -f $stub->{log}, 'the apostrophe-path stub wrote its invocation log' );
}

# The t/251 adjudication on the real tree (PR 410): t/251's go text is
# quoted parser input under its own go stub, so it returns to the
# instrumented suite; the true positives around it do not move.
{
    # This block runs the gate against the real tree, whose fingerprint
    # t/149's probe file can move mid-run: t/149 creates
    # t/dd528-moving-target-probe.tmp during its own gate run and
    # unlinks it at exit, so under a parallel harness the run below
    # could see the tree change between its fingerprints and return
    # EXIT_MOVED. t/148 and t/149 serialise on a shared temp-dir lock
    # for exactly this; this block takes the same lock, in the t/148
    # shape, and holds it for the whole block - the handle is a block
    # lexical, released when the block ends. Staged by Lena on PR 410:
    # with the probe toggling in the tree the unlocked run returned
    # EXIT_MOVED on its sixth run.
    my $serial_lock_dir = File::Spec->tmpdir();
    $serial_lock_dir = '.' if !defined $serial_lock_dir || !-d $serial_lock_dir;
    my $serial_lock_path
      = File::Spec->catfile( $serial_lock_dir, 'developer-dashboard-coverage-gate-148-149.lock' );
    open my $serial_lock_fh, '>>', $serial_lock_path
      or die "cannot open serial lock $serial_lock_path: $!";
    flock $serial_lock_fh, LOCK_EX
      or die "cannot lock $serial_lock_path: $!";

    my $stub = build_stub_path();
    my ( $exit, $output ) = run_real_gate(
        $stub,
        't/251-goroutine-syntax-coverage.t',
        't/1043-websocket-handshake-frames.t',
        't/09-runtime-manager.t',
        't/232-goroutine-process.t',
    );

    is( $exit, 0, 'the gate grades the adjudication set cleanly' );

    my @prove = prove_invocations($stub);
    my ($instrumented)   = grep { $_->{harness_switches} =~ /Devel::Cover/ } @prove;
    my ($uninstrumented) = grep { $_->{harness_switches} eq '(unset)' } @prove;
    my $in  = $instrumented   ? $instrumented->{arguments}   : '';
    my $out = $uninstrumented ? $uninstrumented->{arguments} : '';

    like( $in, qr{t/251-goroutine-syntax-coverage\.t},
        't/251 returns to the instrumented suite: its go text is quoted parser input, not an engine start' );
    unlike( $out, qr{t/251-goroutine-syntax-coverage\.t},
        't/251 is not separated out of the instrumented suite' );
    like( $out, qr{t/1043-websocket-handshake-frames\.t},
        'the websocket family still separates on the real tree' );
    like( $out, qr{t/09-runtime-manager\.t},
        'the named floor stands as named: t/09, the source-string spawn, still separates' );
    like( $in, qr{t/232-goroutine-process\.t},
        'a file with no engine start stays instrumented on the real tree' );
}

done_testing();

__END__

=pod

=head1 NAME

t/1139-coverage-gate-engine-separation.t - pins for the coverage gate's
separation of engine-starting tests by detection

=head1 PURPOSE

An executable specification for the separation step of
C<Local::CoverageGate>: the step that decides which test files run without
Devel::Cover because they start the GoRoutine engine in the test process
itself. The scenarios copy the gate and its checker into a throwaway
repository, stage test files of known shapes, and run the gate against
scripted C<cover> and C<prove> stand-ins that record which suite each file
was assigned to, so the classification is measured rather than asserted.
A final block runs the gate over the real tree and pins the classification
of files whose shapes the reviewers and the testers established by hand,
including the named floor, the WebSocket reach through helpers, and the
quoted-text files that must stay instrumented.

The shapes pinned here are the ones the review rounds on the separation
branch brought into this file, one at a time: multi-level and
function-segment helper resolution and a helper under a C<t/>
subdirectory; the string reductions (quoted C<go> text, the C<$#> sigil,
a regex quote, an autoquoted hash key); executable interpolation,
including a literal brace inside the block, C<qq> interpolation and
C<q{it's}> inside and outside a block; a do-block C<q> literal staying
instrumented; heredoc openers inside strings, with late terminators and
in trailing and whole-line comments; the method-arrow C<q> forms in
interpolation and in plain code; a sigil before a heredoc opener; and
the stub builder working under a path that carries an apostrophe. The
moving-tree check is not this file's: it lives in
C<t/149-coverage-gate-moving-target.t>, and the real-tree block here
takes a lock so its own tree does not move while it runs.

=head1 WHY IT EXISTS

The gate used to separate only a short hand-written list of files. A test
that started the engine in-process and was not on the list ran under
Devel::Cover, died on its thread-clone refusal, and left a no-plan entry
in the report: one production coverage run carried 48 of them and
produced no figure at all, so the suite step failed without saying which
files were responsible. Separation by detection ends that: a file is
separated because its own code, or a helper it loads, reaches the engine,
and this file is what keeps that detection honest as the scanner grows.

=head1 WHEN TO USE

Run it when changing the gate's engine detection, its helper resolution,
or its string, comment or heredoc reduction.

=head1 HOW TO USE

Run it directly while iterating, then run the gate family
(t/148, t/149, t/151, t/155, t/175) before integration.

=head1 WHAT USES IT

The Perl test suite and the repository coverage gate rely on this
contract; the coverage figure for the SkillDispatcher files of issue 390
is graded through the separation this file pins.

=head1 EXAMPLES

Example 1:

  prove -lv t/1139-coverage-gate-engine-separation.t

Run the focused separation scenarios.

=cut
