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

my $ppi_available = eval { require PPI; require PPI::Document; PPI::Document->new( \\q{my $x = 1;} ) or die; 1 } ? 1 : 0;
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

# One bounded child, streams in separate files, never a pipe to drain.
sub _run {
    my $bound = ( @_ && $_[0] =~ /\A\d+\z/ ) ? shift @_ : 30;
    my (@argv) = @_;
    my $out = File::Spec->catfile( $root, 'child-out.txt' );
    my $err = File::Spec->catfile( $root, 'child-err.txt' );
    open my $in_fh, '<', File::Spec->devnull or die $!;
    open my $out_fh, '>', $out or die $!;
    open my $err_fh, '>', $err or die $!;
    my $pid = IPC::Open3::open3(
        '<&' . fileno($in_fh), '>&' . fileno($out_fh), '>&' . fileno($err_fh), @argv );
    my $status;
    my $deadline = time + $bound;
    while ( time < $deadline ) {
        my $done = waitpid( $pid, WNOHANG );
        if ( $done == $pid ) { $status = $?; last }
        if ( $done == -1 ) { $status = -1; last }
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

sub _verdict {
    my ($text) = @_;
    $text =~ s/__F__/$F/g;
    _write( $fixture, $text );
    my ( $c_status, $c_out, $c_err ) = _run( $^X, '-c', $fixture );
    my $syntax_ok = ( $c_status eq '0' );
    my $cwd = File::Spec->rel2abs( File::Spec->curdir );
    chdir $root or die "chdir $root: $!";
    my ( $status, $out, $err ) = _run( $^X, File::Spec->catfile( 't', '246-no-direct-perl-' . $F . '.t' ) );
    chdir $cwd or die "chdir back: $!";
    my $all = $out . $err;
    my ($caught_line) = $all =~ /fixture644\.t:(\d+)/;
    return {
        syntax_ok => $syntax_ok,
        syntax_diag => $c_out . $c_err,
        status => $status,
        output => $all,
        caught => ( $caught_line // 0 ),
        failed => ( $all =~ /^not ok /m ? 1 : 0 ),
        ran => ( $all =~ /^(?:ok|not ok) /m ? 1 : 0 ),
    };
}

sub _cell {
    my ( $want, $name, $text ) = @_;
    my $v = _verdict($text);
    # Caught means the guard failed, at the fixture line, with a
    # non-zero exit: naming the file in a passing diag is not a catch.
    my $ok = $v->{syntax_ok} && $v->{ran} && $v->{status} ne 'timeout'
      && ( $want eq 'caught'
        ? ( $v->{caught} && $v->{caught} <= 2 && $v->{failed} && $v->{status} ne '0' )
        : ( !$v->{caught} && !$v->{failed} && $v->{status} eq '0' ) );
    ok( $ok, "$name is $want" )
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
);
_cell( 'caught', $_->[0], $_->[1] ) for @caught_a;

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
);
_cell( 'clean', $_->[0], $_->[1] ) for @clean_a;

my @tier_b = (
    [ 'caught', 'call with parentheses on the next line', "my \$p = __F__\n();\n" ],
    [ 'clean', 'quoted heredoc body', "my \$s = <<'END644';\n__F__()\nEND644\n" ],
    [ 'clean', 'multiline double quoted string', "my \$s = \"a\n__F__()\nb\";\n" ],
    [ 'clean', 'method arrow split across lines', "my \$o = bless {}, 'X644';\n\$o->\n__F__();\n" ],
    [ 'clean', 'regex literal', q#"x" =~ /__F__()/;# . "\n" ],
    [ 'clean', 'substitution replacement', q#my $s = 'a'; $s =~ s/a/__F__()/;# . "\n" ],
);
SKIP: {
    skip 'PPI does not load here; tier B structure cells are not claimed by the regex fallback',
      scalar @tier_b
      if !$ppi_available;
    _cell( $_->[0], $_->[1], $_->[2] ) for @tier_b;
}

TODO: {
    local $TODO = 'deliberate alias evasion, residual per issue 644 investigation; ruling wanted before it gates';
    _cell( 'caught', 'coderef alias', q~my $c = \&__F__;~ . "\n" );
    _cell( 'caught', 'glob CODE alias', q~my $c = *__F__{CODE};~ . "\n" );
    _cell( 'caught', 'goto alias', q~sub s644 { goto &__F__ }~ . "\n" );
}

# Road b honesty: the guard names its engine and its denominator, so
# a leg can never read a fallback or a vacuous scan as the full guard.
{
    my $v = _verdict("my \$x = 1;\n");
    # The named engine must be the engine this leg can run: a PPI leg
    # claiming the fallback, or a fallback leg claiming PPI, reds.
    if ($ppi_available) {
        like( $v->{output}, qr/\bPPI\b/, 'a leg with PPI names PPI as its engine' );
    }
    else {
        like( $v->{output}, qr/regex fallback/i,
            'a leg without PPI names the regex fallback, never PPI' );
    }
    my ($scanned) = $v->{output} =~ /scanned\s+(\d+)\s+files/i;
    ok( defined $scanned && $scanned >= 4,
        'the denominator covers the whole staged corpus, not a vacuous count' )
      or diag 'scanned=' . ( $scanned // 'unnamed' ) . "\n$v->{output}";
    is( $v->{status}, '0', 'an ordinary clean corpus still passes whole' );
}

# The real corpus, where it was right, still judged the same: the
# guard passes over this repository and its denominator is the real
# file count, so a scanner that quietly scans nothing cannot green.
{
    my $cwd = File::Spec->rel2abs( File::Spec->curdir );
    chdir $repo or die "chdir $repo: $!";
    my ( $status, $out, $err ) =
      _run( 300, $^X, File::Spec->catfile( 't', '246-no-direct-perl-' . $F . '.t' ) );
    chdir $cwd or die "chdir back: $!";
    is( $status, '0', 'the real repository corpus passes the guard whole' )
      or diag $out . $err;
    my ($scanned) = ( $out . $err ) =~ /scanned\s+(\d+)\s+files/i;
    ok( defined $scanned && $scanned >= 500,
        'the real denominator is the repository, hundreds of files' )
      or diag 'scanned=' . ( $scanned // 'unnamed' );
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
through a variable or concatenation, a call spelled by concatenation,
and PPI Unknown tokens on the real corpus, which the implementation
must assert rather than skip silently.

=cut
