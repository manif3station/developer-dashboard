#!/usr/bin/env perl

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IPC::Open3 ();
use POSIX qw(WNOHANG);
use Test::More;

# Issue 644, road b (Ryan, 19 Dec 2026): PPI where it is available,
# a named regex fallback where it is not, and the guard never absent.
# Tier A cells are ordinary shapes and must hold under either engine.
# Tier B cells need real structure; they run live only when PPI loads
# and skip by name otherwise, so a fallback leg never claims them.
# Deliberate alias evasion is TODO, not gate, per the investigation.

my $F = 'fo' . 'rk';
my $repo = File::Spec->catdir( $Bin, File::Spec->updir );
my $scanner_src = File::Spec->catfile( $repo, 't', '246-no-direct-perl-' . $F . '.t' );
ok( -f $scanner_src, 'the real t/246 scanner stands in the repository' );

my $ppi_available = eval { require PPI; require PPI::Document; PPI::Document->new( \q{my $x = 1;} ) or die; 1 } ? 1 : 0;
note $ppi_available ? 'PPI loads here: tier B cells are live'
  : 'PPI does not load here: tier B cells skip by name, tier A still gates';

my $root = tempdir( CLEANUP => 1 );
for my $dir ( [ 'lib', 'Developer', 'Dashboard' ], ['t'], [ 't', 'lib', 'Local' ] ) {
    make_path( File::Spec->catdir( $root, @{$dir} ) );
}
sub _write {
    my ( $path, $text ) = @_;
    open my $fh, '>', $path or die "write $path: $!";
    binmode $fh;
    print {$fh} $text or die "write $path: $!";
    close $fh or die "close $path: $!";
    return;
}
sub _slurp {
    my ($path) = @_;
    open my $fh, '<', $path or die "read $path: $!";
    local $/;
    my $text = <$fh>;
    close $fh;
    return defined $text ? $text : q{};
}
_write( File::Spec->catfile( $root, 't', '246-no-direct-perl-' . $F . '.t' ), _slurp($scanner_src) );
_write( File::Spec->catfile( $root, 'lib', 'Developer', 'Dashboard', 'CollectorRunner.pm' ), "1;\n" );
_write( File::Spec->catfile( $root, 't', '153-collector-loop-accumulation.t' ), "1;\n" );
_write( File::Spec->catfile( $root, 't', 'lib', 'Local', 'CollectorFixture.pm' ), "1;\n" );
my $fixture = File::Spec->catfile( $root, 't', 'fixture644.t' );

# Forcing the fallback needs no seam in the guard: a shim first in
# @INC makes PPI unloadable, so every leg judges the regex fallback,
# and a leg with real PPI judges tier A under both engines. The shim
# stands outside lib and t, so it never joins the scanned corpus.
my $shim = File::Spec->catdir( $root, 'shim644' );
make_path( File::Spec->catdir( $shim, 'PPI' ) );
_write( File::Spec->catfile( $shim, 'PPI.pm' ),
    "die 'PPI forced unavailable by t/1206\n';\n" );
_write( File::Spec->catfile( $shim, 'PPI', 'Document.pm' ),
    "die 'PPI forced unavailable by t/1206\n';\n" );

# One bounded child, streams in separate files, never a pipe to drain.
# Children run sequentially; the per-run counter keeps each run's
# files its own anyway, so no later parallel use can share them.
my $run_seq = 0;
sub _run {
    my $bound = ( @_ && $_[0] =~ /\A\d+\z/ ) ? shift @_ : 30;
    my (@argv) = @_;
    my $seq = ++$run_seq;
    my $out = File::Spec->catfile( $root, "child-out-$$-$seq.txt" );
    my $err = File::Spec->catfile( $root, "child-err-$$-$seq.txt" );
    open my $in_fh, '<', File::Spec->devnull or die $!;
    open my $out_fh, '>', $out or die $!;
    open my $err_fh, '>', $err or die $!;
    my $pid = IPC::Open3::open3(
        '<&' . fileno($in_fh), '>&' . fileno($out_fh), '>&' . fileno($err_fh), @argv );
    my $status;
    my $started  = time;
    my $deadline = $started + $bound;
    my $beat     = $started + 15;
    while ( time < $deadline ) {
        my $done = waitpid( $pid, WNOHANG );
        if ( $done == $pid ) { $status = $?; last }
        if ( $done == -1 ) { $status = -1; last }
        # Proof 1300: the real PPI corpus child ran past the proof
        # failsafe's 3 minutes of silence with zero not-ok, because
        # its output stands in files and this parent said nothing.
        # A heartbeat while waiting is honest output: it names the
        # wait and its clock, never a verdict. Proof 1304: it must
        # be a real test result, never a TAP comment - the proof
        # formatter on Unix legs strips every comment and plan line
        # (Windows alone showed them), so note() progress was
        # invisible to the failsafe and 1304 died silent again with
        # zero not-ok. The cell asserts the child still runs.
        if ( time >= $beat ) {
            ok( $done == 0, 'bounded scanner child still running, '
                  . ( time - $started ) . " seconds of $bound" );
            $beat = time + 15;
        }
        select undef, undef, undef, 0.05;
    }
    if ( !defined $status ) {
        kill 9, $pid;
        my $reap_deadline = time + 5;
        while ( time < $reap_deadline ) {
            my $done = waitpid( $pid, WNOHANG );
            last if $done == $pid || $done == -1;
            select undef, undef, undef, 0.05;
        }
        $status = 'timeout';
    }
    close $in_fh; close $out_fh; close $err_fh;
    return ( $status, _slurp($out), _slurp($err) );
}

sub _scan {
    my ( $engine, $dir, $bound ) = @_;
    $dir   //= $root;
    $bound //= 30;
    my $cwd = File::Spec->rel2abs( File::Spec->curdir );
    chdir $dir or die "chdir $dir: $!";
    # The directory is restored whatever the child does: a dying
    # _run must not leave every later cell in the staged root.
    my @result;
    my $ok = eval {
        @result = _run(
            $bound, $^X,
            ( $engine eq 'fallback' ? "-I$shim" : () ),
            File::Spec->catfile( 't', '246-no-direct-perl-' . $F . '.t' )
        );
        1;
    };
    my $error = $@;
    chdir $cwd or die "chdir back: $!";
    die $error if !$ok;
    return ( $result[0], $result[1] . $result[2] );
}

sub _verdict {
    my ( $text, $engine ) = @_;
    $engine //= 'fallback';
    $text =~ s/__F__/$F/g;
    _write( $fixture, $text );
    my ( $c_status, $c_out, $c_err ) = _run( $^X, '-c', $fixture );
    my ( $status, $all ) = _scan($engine);
    my ($caught_line) = $all =~ /fixture644\.t:(\d+)/;
    return {
        syntax_ok   => ( $c_status eq '0' ),
        syntax_diag => $c_out . $c_err,
        status      => $status,
        output      => $all,
        caught      => ( $caught_line // 0 ),
        failed      => ( $all =~ /^not ok /m ? 1 : 0 ),
        ran         => ( $all =~ /^(?:ok|not ok) /m ? 1 : 0 ),
    };
}

sub _cell {
    my ( $want, $name, $text, $engine ) = @_;
    $engine //= 'fallback';
    my $v = _verdict( $text, $engine );
    # Caught means the guard failed, at the fixture line, with a
    # non-zero exit: naming the file in a passing diag is not a catch.
    my $ok = $v->{syntax_ok} && $v->{ran} && $v->{status} ne 'timeout'
      && ( $want eq 'caught'
        ? ( $v->{caught} && $v->{caught} <= 2 && $v->{failed} && $v->{status} ne '0' )
        : ( !$v->{caught} && !$v->{failed} && $v->{status} eq '0' ) );
    ok( $ok, "$name is $want ($engine)" )
      or diag "syntax=$v->{syntax_ok} $v->{syntax_diag} status=$v->{status} caught=$v->{caught}\n$v->{output}";
    return $v;
}

my @caught_a = (
    [ 'plain call control', q~my $p = __F__();~ . "\n" ],
    [ 'defined-or control', q~my $p = __F__ // die;~ . "\n" ],
    [ 'apostrophes in double quotes beside a call',
        q~warn "can't start"; my $p = __F__(); die "can't go";~ . "\n" ],
    [ 'parenthesised bareword', q~my $p = (__F__);~ . "\n" ],
    [ 'bareword in a condition', q~if (__F__) { print 1 }~ . "\n" ],
    [ 'bareword in arithmetic', q~my $p = __F__ + 0;~ . "\n" ],
    [ 'bareword or die', q~my $p = __F__ or die;~ . "\n" ],
    [ 'bareword and print', q~__F__ and print 1;~ . "\n" ],
    [ 'bareword compared', q~my $c = __F__ == 0;~ . "\n" ],
    [ 'bareword ternary', q~my $c = __F__ ? 1 : 0;~ . "\n" ],
    [ 'bareword returned', q~sub s644 { return __F__ }~ . "\n" ],
    [ 'bareword in a print list', q~print __F__, "\n";~ . "\n" ],
    [ 'CORE bareword or die', q~my $p = CORE::__F__ or die;~ . "\n" ],
    [ 'ampersand call', q~my $p = &__F__();~ . "\n" ],
    [ 'string eval double quoted', q~my $p = eval "__F__()";~ . "\n" ],
    [ 'string eval single quoted', q~my $p = eval '__F__()';~ . "\n" ],
    [ 'hash literal then a call on a final line with no newline',
        q~my $h = q{#}; my $p = __F__();~ ],
    [ 'qq interpolation control', q~my $s = qq/${\__F__()}/;~ . "\n" ],
    [ 'double quote interpolation control', q~my $s = "${\__F__()}";~ . "\n" ],
    [ 'qx interpolation control', q~my $s = qx/echo ${\__F__()}/;~ . "\n" ],
    [ 'ampersand CORE control', q~my $p = &CORE::__F__();~ . "\n" ],
    [ 'block eval real call control', q~my $p = eval { __F__() };~ . "\n" ],
    [ 'negated control', q~my $c = !__F__();~ . "\n" ],
    [ 'regex code block control', q#"a" =~ /(?{ __F__() })/;# . "\n" ],
    [ 'eval q literal control', q~my $p = eval q{__F__()};~ . "\n" ],
    [ 'hash in a substitution then a call',
        q!my $s = 'a'; $s =~ s#a#b#; my $p = __F__();! . "\n" ],
    [ 'hash in a match then a call',
        q!my $s = 'a'; $s =~ m#a#; my $p = __F__();! . "\n" ],
    [ 'substitution with e running a call',
        q#my $s = 'a'; $s =~ s/a/__F__()/e;# . "\n" ],
    [ 'bareword as a hash value', q~my $h = { p => __F__ };~ . "\n" ],
    [ 'CORE string eval', q~my $p = CORE::eval "__F__()";~ . "\n" ],
    [ 'string eval in doubled parentheses', q~my $p = eval(("__F__()"));~ . "\n" ],
    [ 'bareword first in a hash slice', q~my %h; my @v = @h{__F__,other};~ . "\n" ],
    [ 'bareword later in a hash slice', q~my %h; my @v = @h{other,__F__};~ . "\n" ],
    [ 'unary plus string eval', q~my $p = eval + "__F__()";~ . "\n" ],
    [ 'division after a do block', q~my $x = do { 2 } / __F__();~ . "\n" ],
    [ 'ternary bareword is not a label', q~my $c = 1 ? __F__ : 0;~ . "\n" ],
    [ 'interpolation under an equals delimiter', q~my $s = qq=${\__F__()}=;~ . "\n" ],
);

my @clean_a = (
    [ 'trailing comment', q~my $x = 1; # __F__()~ . "\n" ],
    [ 'escaped interpolation in double quotes', q~my $s = "\${__F__()}";~ . "\n" ],
    [ 'escaped interpolation in qq', q~my $s = qq/\${__F__()}/;~ . "\n" ],
    [ 'block eval holding a literal', q~eval { my $t = q/__F__()/; };~ . "\n" ],
    [ 'DATA section', "my \$x = 1;\n__DATA__\n__F__()\n" ],
    [ 'prototype declaration', q~sub __F__ ();~ . "\n" ],
    [ 'plain string control', q~my $s = "__F__()";~ . "\n" ],
    [ 'q literal control', q~my $s = q/__F__()/;~ . "\n" ],
    [ 'hash keys control', q~my %h = (__F__ => 1); my $v = $h{__F__};~ . "\n" ],
    [ 'method control', q~my $o = bless {}, 'X644'; $o->__F__();~ . "\n" ],
    [ 'other package control', q~Other644::__F__();~ . "\n" ],
    [ 'coderef control', q~my $__F__ = sub { 1 }; $__F__->();~ . "\n" ],
    [ 'full line comment control', q~# __F__()~ . "\nmy \$x = 1;\n" ],
    [ 'POD control', "=head1 X\n\n__F__()\n\n=cut\n\nmy \$x = 1;\n" ],
    [ 'variable interpolation only',
        q~my $__F__ = 1; my $s = "$__F__() ${__F__}";~ . "\n" ],
    [ 'block eval holding a method call',
        q~my $o = bless {}, 'X644'; eval { $o->__F__() };~ . "\n" ],
    [ 'block eval holding a quoted literal', q~eval { "__F__()" };~ . "\n" ],
    [ 'escaped interpolation in qx', q~my $s = qx/echo \${__F__()}/;~ . "\n" ],
    [ 'bareword as a hash key alone', q~my $h = { __F__ => 1 };~ . "\n" ],
    [ 'q under an equals delimiter', q~my $s = q=__F__()=;~ . "\n" ],
    [ 'match under an equals delimiter', q#my $s = 'x'; $s =~ m=__F__()=;# . "\n" ],
    [ 'statement regex after a block', q~if (1) { } /__F__()/;~ . "\n" ],
    [ 'label after a subroutine', q~sub s644 { 1 } __F__: print 1;~ . "\n" ],
    # A bareword slice is a call, not a key (optree proved 19 Dec
    # 2026: the slice carries a real call op; only the single
    # subscript autoquotes). My first pin had this clean: fixture
    # fault, corrected to caught above, quoted forms clean here.
    [ 'hash slice qw keys', q~my %h; my @v = @h{qw(__F__ other)};~ . "\n" ],
    [ 'hash slice quoted keys', q~my %h; my @v = @h{'__F__','other'};~ . "\n" ],
    [ 'method named eval holding a literal',
        q~my $o = bless {}, 'X644'; $o->eval("__F__()");~ . "\n" ],
);
# Tier A under the forced fallback on every leg, and again under
# real PPI where PPI exists: neither engine can ship unjudged.
for my $engine ('fallback') {
    _cell( 'caught', $_->[0], $_->[1], $engine ) for @caught_a;
    _cell( 'clean',  $_->[0], $_->[1], $engine ) for @clean_a;
}
SKIP: {
    skip 'PPI does not load here; tier A under PPI is not claimed',
      @caught_a + @clean_a
      if !$ppi_available;
    _cell( 'caught', $_->[0], $_->[1], 'ppi' ) for @caught_a;
    _cell( 'clean',  $_->[0], $_->[1], 'ppi' ) for @clean_a;
}

my @tier_b = (
    [ 'caught', 'call with parentheses on the next line', "my \$p = __F__\n();\n" ],
    [ 'clean', 'quoted heredoc body', "my \$s = <<'END644';\n__F__()\nEND644\n" ],
    [ 'clean', 'multiline double quoted string', "my \$s = \"a\n__F__()\nb\";\n" ],
    [ 'clean', 'method arrow split across lines', "my \$o = bless {}, 'X644';\n\$o->\n__F__();\n" ],
    [ 'clean', 'regex literal', q#"x" =~ /__F__()/;# . "\n" ],
    [ 'clean', 'substitution replacement', q#my $s = 'a'; $s =~ s/a/__F__()/;# . "\n" ],
    [ 'caught', 'interpolating heredoc',
        "my \$s = <<END644;\n\${\\__F__()}\nEND644\n" ],
);
SKIP: {
    skip 'PPI does not load here; tier B structure cells are not claimed by the regex fallback',
      scalar(@tier_b) + 1
      if !$ppi_available;
    _cell( $_->[0], $_->[1], $_->[2], 'ppi' ) for @tier_b;
    # Unparseable source under PPI is loud, never a clean scan: the
    # syntax premise is that this fixture does not compile.
    my $v = _verdict( "sub broken644 {\n", 'ppi' );
    ok( !$v->{syntax_ok} && $v->{status} ne '0' && $v->{status} ne 'timeout',
        'unparseable source under PPI fails loudly, never clean (ppi)' )
      or diag "status=$v->{status}\n$v->{output}";
}

TODO: {
    local $TODO = 'deliberate alias evasion, residual per issue 644 investigation; ruling wanted before it gates';
    _cell( 'caught', 'coderef alias', q~my $c = \&__F__;~ . "\n" );
    _cell( 'caught', 'glob CODE alias', q~my $c = *__F__{CODE};~ . "\n" );
    _cell( 'caught', 'goto alias', q~sub s644 { goto &__F__ }~ . "\n" );
}

# Scope mutations, under each engine this leg can run: a call planted
# in a lib module or a script must red, and each stale-claim assertion
# must still bite, so narrowing the corpus or deleting an assertion
# cannot green.
{
    my @engines = ( 'fallback', $ppi_available ? 'ppi' : () );
    my @plants  = (
        [ 'lib module', File::Spec->catfile( $root, 'lib', 'Developer', 'Dashboard', 'Plant644.pm' ),
          'Plant644\.pm:1' ],
        [ 'script', File::Spec->catfile( $root, 't', 'plant644.pl' ), 'plant644\.pl:1' ],
    );
    my @stale = (
        [ File::Spec->catfile( $root, 'lib', 'Developer', 'Dashboard', 'CollectorRunner.pm' ),
          "# newly ${F}ed collector pid\n1;\n" ],
        [ File::Spec->catfile( $root, 't', '153-collector-loop-accumulation.t' ),
          "# start_loop is a plain $F\n1;\n" ],
        [ File::Spec->catfile( $root, 't', 'lib', 'Local', 'CollectorFixture.pm' ),
          "# ${F}ed fixture child\n1;\n" ],
    );
    for my $engine (@engines) {
        _write( $fixture, "my \$x = 1;\n" );
        for my $plant (@plants) {
            _write( $plant->[1], "my \$p = $F();\n1;\n" );
            my ( $status, $all ) = _scan($engine);
            ok( $status ne '0' && $all =~ /^not ok /m && $all =~ /$plant->[2]/,
                "a call planted in a $plant->[0] is caught by name ($engine)" )
              or diag "status=$status\n$all";
            unlink $plant->[1] or die "unlink $plant->[1]: $!";
        }
        for my $stale (@stale) {
            _write( $stale->[0], $stale->[1] );
            my ( $status, $all ) = _scan($engine);
            ok( $status ne '0' && $all =~ /^not ok /m,
                "a stale claim in $stale->[0] still reds ($engine)" )
              or diag "status=$status\n$all";
            _write( $stale->[0], "1;\n" );
        }
    }
    if ( !$ppi_available ) {
        note 'PPI scope mutations not claimed on this leg';
    }
}

# Road b honesty, exact words: the guard prints exactly one of
# "engine: PPI" or "engine: regex fallback", and "scanned N files"
# with N the whole corpus. The other engine phrase must be absent.
{
    my $v = _verdict( "my \$x = 1;\n", 'fallback' );
    ok( $v->{output} =~ /engine: regex fallback\b/
          && $v->{output} !~ /engine: PPI\b/,
        'the forced fallback names exactly the regex fallback engine' )
      or diag $v->{output};
    my ($scanned) = $v->{output} =~ /scanned\s+(\d+)\s+files/i;
    is( $scanned, 4, 'the staged denominator is exactly the four staged files' )
      or diag $v->{output};
    is( $v->{status}, '0', 'an ordinary clean corpus still passes whole' );
    SKIP: {
        skip 'PPI does not load here; the PPI engine phrase is not claimed', 2
          if !$ppi_available;
        my $p = _verdict( "my \$x = 1;\n", 'ppi' );
        ok( $p->{output} =~ /engine: PPI\b/
              && $p->{output} !~ /engine: regex fallback\b/,
            'a PPI leg names exactly the PPI engine' )
          or diag $p->{output};
        my ($n) = $p->{output} =~ /scanned\s+(\d+)\s+files/i;
        is( $n, 4, 'the PPI staged denominator is exactly four' );
    }
}

# The real corpus, where it was right, still judged the same, with the
# denominator derived here independently: every .pm, .pl and .t under
# lib and t except the scanner itself. Dropping a suffix or a tree reds.
{
    require File::Find;
    my $expected = 0;
    File::Find::find(
        {   no_chdir => 1,
            wanted   => sub {
                return unless -f $_ && /\.(?:pm|pl|t)\z/;
                return if /(?:^|[\\\/])246-no-direct-perl-\Q$F\E\.t\z/;
                ++$expected;
            },
        },
        File::Spec->catdir( $repo, 'lib' ),
        File::Spec->catdir( $repo, 't' ),
    );
    ok( $expected > 500, "the independent real denominator is the repository ($expected files)" );
    # 900, not 300: proof 1300 had the PPI corpus still scanning at
    # 318 seconds under load 15. The bound exists to name a hang,
    # never to race a loaded box; the heartbeat above keeps the
    # no-output failsafe fed meanwhile.
    for my $engine ( 'fallback', $ppi_available ? 'ppi' : () ) {
        my ( $status, $all ) = _scan( $engine, $repo, 900 );
        is( $status, '0', "the real repository corpus passes the guard whole ($engine)" )
          or diag $all;
        my ($scanned) = $all =~ /scanned\s+(\d+)\s+files/i;
        is( $scanned, $expected, "the real denominator is exact ($engine)" )
          or diag 'scanned=' . ( $scanned // 'unnamed' ) . " expected=$expected";
    }
}

# Exact location, Q on PR 648. An ampersand symbol spells the word,
# so it keeps its real PPI location; a heredoc opener does not spell
# what its body runs, so a line defaulted from the opener alone
# reports the body near line 1 however deep it stands. The verdict
# was right either way; the place named must be the place it stands.
{
    my $pad = "# ordinary leading lines\n" x 4;
    for my $engine ( 'fallback', $ppi_available ? 'ppi' : () ) {
        my $v = _verdict( $pad . "my \$p = &__F__();\n", $engine );
        is( $v->{caught}, 5, "an ampersand call is named at its own line ($engine)" )
          or diag $v->{output};
        my $h = _verdict(
            $pad . "my \$s = <<END644;\n" . '${\\__F__()}' . "\nEND644\n",
            $engine );
        is( $h->{caught}, 6, "a heredoc interpolation is named at its own line ($engine)" )
          or diag $h->{output};
    }
    if ( !$ppi_available ) {
        note 'PPI exact-location cells not claimed on this leg';
    }
}

# Progress, proof 1300. t/246 printed nothing until the whole scan
# ended: on the VM leg the PPI corpus met the 3-minute no-output
# failsafe inside t/1206 and the 5-minute startup failsafe alone,
# zero not-ok both times, load 15. The contract pinned here: the
# engine is named before the scan, then a progress note at least
# every 10 files ("progress: <done> of <total> files"), then the
# exact final denominator. Count based, never clock based, so the
# cell is deterministic on any box; 10 files is far inside a
# 3-minute silence even loaded, where 623 files took over 318
# seconds. Content and order are what a captured child can prove;
# that the notes stand inside the scan loop, not printed at the
# end, is the hostile read's to verify. Proof 1304: notes were not
# enough. The Unix proof formatter strips TAP comments and plans
# whole (every # line in that console is Windows), so the VM met
# both failsafes again, zero not-ok, progress printing unseen.
# Engine and progress must therefore be real ok results, the one
# shape every formatter passes. Count varies with the corpus;
# done_testing carries it.
{
    my $proot = tempdir( CLEANUP => 1 );
    for my $dir ( [ 'lib', 'Developer', 'Dashboard' ], ['t'], [ 't', 'lib', 'Local' ] ) {
        make_path( File::Spec->catdir( $proot, @{$dir} ) );
    }
    _write( File::Spec->catfile( $proot, 't', '246-no-direct-perl-' . $F . '.t' ), _slurp($scanner_src) );
    _write( File::Spec->catfile( $proot, 'lib', 'Developer', 'Dashboard', 'CollectorRunner.pm' ), "1;\n" );
    _write( File::Spec->catfile( $proot, 't', '153-collector-loop-accumulation.t' ), "1;\n" );
    _write( File::Spec->catfile( $proot, 't', 'lib', 'Local', 'CollectorFixture.pm' ), "1;\n" );
    for my $n ( 1 .. 60 ) {
        _write( File::Spec->catfile( $proot, 't', sprintf( 'ordinary644-%02d.t', $n ) ),
            "my \$x$n = $n;\n" );
    }
    for my $engine ( 'fallback', $ppi_available ? 'ppi' : () ) {
        my ( $status, $all ) = _scan( $engine, $proot, 120 );
        my @progress = $all =~ /^ok \d+ - progress:\s*(\d+)\s+of\s+63\s+files/gm;
        my $gaps_ok = @progress >= 6 && $progress[0] <= 10;
        for my $i ( 1 .. $#progress ) {
            $gaps_ok = 0 if $progress[$i] <= $progress[ $i - 1 ]
              || $progress[$i] - $progress[ $i - 1 ] > 10;
        }
        ok( $status eq '0' && $gaps_ok,
            "the scan names progress as real results at least every 10 files ($engine)" )
          or diag "status=$status progress=[@progress]\n$all";
        my $engine_at   = $all =~ /^ok \d+ - engine:/m ? $-[0] : -1;
        my $progress_at = index( $all, 'progress:' );
        ok( $engine_at >= 0 && $progress_at > $engine_at
              && $all =~ /scanned\s+63\s+files/,
            "the engine is named before progress and the denominator stays exact ($engine)" )
          or diag $all;
    }
    if ( !$ppi_available ) {
        note 'PPI progress cells not claimed on this leg';
    }
}

done_testing;

__END__

=head1 NAME

t/1206-issue644-fork-scanner.t - the direct process call scanner judged shape by shape

=head1 PURPOSE

Pins issue 644 road b: t/246 uses PPI where PPI is available and a
named regex fallback where it is not, and the guard is never absent.
Ordinary call shapes must be caught and ordinary non-calls must stay
clean under either engine; structure-only shapes are live only with
PPI and skip by name otherwise.

=head1 WHY IT EXISTS

The investigation at master abf26dbb proved the line regex misses how
people ordinarily write the call (bareword in a condition, or die,
arithmetic, a print list), misses the ampersand form and literal
string eval, and rejects trailing comments, escaped interpolations,
literals in a block eval and DATA sections. Comment stripping was
dead code, because the line was never chomped. PPI alone would
regress interpolation and regex code block catches, so those stand
as controls: structure plus token content, never tokens alone.

=head1 WHEN TO USE

Run when changing t/246, its engines, or the dependency lines that
provision PPI.

=head1 HOW TO USE

  prove -lv t/1206-issue644-fork-scanner.t

Each fixture is built at runtime in a tempdir, syntax checked, and
judged by the real t/246 copied beside the three files it requires,
so this file never becomes corpus for the guard it pins. Children
are bounded at 30 seconds with separate streams.

=head1 WHAT USES IT

The issue 644 branch and its proof legs. A leg without PPI proves
tier A only and says so in its skip words; that is not a tier B pass.

=head1 EXAMPLES

  prove -lv t/1206-issue644-fork-scanner.t t/246-no-direct-perl-fork.t

Residuals, not gate: deliberate aliases (TODO above), string eval
through a variable or concatenation, and a call spelled by
concatenation. Unparseable source under PPI is pinned loud above;
PPI Unknown tokens inside otherwise parseable real corpus files are
a named residual here, not a cell, because no such file can be
staged honestly without PPI on the writing leg. The Windows child
shape (open3, WNOHANG, kill 9) is unproven by name until a Windows
leg runs it; children are bounded, so the worst case is a named
timeout, never a hang. Road b itself still needs recording in
issue 644 by Ryan: the ticket body as read on 19 Dec 2026 has no
regex fallback in it. Hostile residuals: a format body and a
shadowed constant are still read as calls by the fallback. Cost met the failsafe in proof
1300, zero not-ok, so progress is a cell above now and this
file heartbeats while a corpus child runs. A single file whose
PPI parse alone outlasts a no-output bound would still trip
it; pre-filtering on the literal word, with both counts
asserted, is the sound shape if that day comes.

=cut
