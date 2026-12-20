use strict;
use warnings;

# Issue 714: the C ps1 engine took a character length from the UTF-8
# lead byte alone, so a truncated final sequence in a collector label
# or icon stepped utf8_count over the NUL terminator into heap (proven
# under AddressSanitizer in the investigation) and made utf8_first_char
# copy bytes past the terminator. A crash pin would be heap-dependent
# and flaky, so these pins are deterministic instead: a small harness
# compiles the real Ps1Engine.h and calls the real helpers on buffers
# whose bytes PAST the NUL are staged poison inside the same
# allocation. A bounded helper never sees the poison and answers the
# exact staged count; the old lead-only length walks into the poison
# and answers a different, named number every run. Invalid
# continuations inside the string decide the same rule without any
# terminator involved. The tmux road then runs the real helper: an
# invalid four-byte lead icon must count one per byte, so the width
# decision at the exact boundary is reproducible, never heap-shaped.
# Scope is bounded length only: refusing invalid UTF-8 in the C JSON
# reader, and overlong or surrogate forms, are out of scope and are
# deliberately not pinned here.

use Test::More;
use Capture::Tiny qw(capture);
use Config ();
use File::Find qw(find);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Local::WebSocketProbe;
use Local::NativeCommand qw(run_shell_command parse_posix_command);
use Cwd qw(getcwd);

my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $XLIB = File::Spec->catdir( $REPO, 'xlib' );

sub _slurp {
    my ($file) = @_;
    open my $fh, '<', $file or die "$file: $!";
    binmode $fh;
    local $/;
    my $data = <$fh>;
    close $fh;
    return defined $data ? $data : '';
}

sub _spew {
    my ( $file, $data ) = @_;
    open my $fh, '>', $file or die "$file: $!";
    binmode $fh;
    print {$fh} $data;
    close $fh;
    return;
}

# ---------------------------------------------------------------------
# The harness: real header, real helpers, poison past every NUL.
# ---------------------------------------------------------------------

my $scratch = tempdir( CLEANUP => 1 );
my $source  = File::Spec->catfile( $scratch, 'harness.c' );

# Ps1Engine.h is not a standalone header: the shipped unit is
# xlib/HtmlEscape.xs, which includes EXTERN.h/perl.h/XSUB.h first, and
# on Windows Perl's own headers supply the two-argument mkdir, flock
# and LOCK_EX, lstat and geteuid the engine uses (proof 1397: the
# Windows source build passed, this harness including the header
# alone did not). Linking a standalone harness against libperl is not
# portable either (no libperl on static Perls). So the harness
# compiles the shipped seats extracted VERBATIM from the real header
# at run time - Buf and its three helpers, utf8_char_len, utf8_count,
# utf8_first_char - brace-matched, each exactly once, each asserted a
# substring of the header verbatim modulo line endings (CRLF
# checkouts, e.g. Windows autocrlf, are normalised to LF before
# extraction; the code itself is never altered). A mutant in the
# header is
# therefore the code this harness runs; the whole header is compiled
# by the real XS build on every leg, and the tmux road below runs the
# shipped binary.
sub _normalise_line_endings {
    my ($text) = @_;
    $text =~ s/\r\n/\n/g;
    $text =~ s/\r/\n/g;
    return $text;
}
my $raw_header = _slurp( File::Spec->catfile( $XLIB, 'Ps1Engine.h' ) );
sub _seats_from {
    my ($header) = @_;
    $header = _normalise_line_endings($header);
    my $seat = sub {
        my ($pattern) = @_;
        my @starts;
        while ( $header =~ /$pattern/g ) { push @starts, $-[0] }
        return undef if @starts != 1;
        my $open = index( $header, '{', $starts[0] );
        return undef if $open < 0;
        my $depth = 0;
        for my $i ( $open .. length($header) - 1 ) {
            my $c = substr( $header, $i, 1 );
            $depth++ if $c eq '{';
            $depth-- if $c eq '}';
            if ( $depth == 0 ) {
                my $end = $i + 1;
                $end++ while $end < length($header)
                  && substr( $header, $end, 1 ) =~ /[A-Za-z0-9_ ;]/;
                return substr( $header, $starts[0], $end - $starts[0] ) . "\n";
            }
        }
        return undef;
    };
    my @seats = (
        $seat->(qr/^typedef struct \{[^}]*\} Buf;/m) ? ( $header =~ /^(typedef struct \{[^}]*\} Buf;)/m )[0] . "\n" : undef,
        map { $seat->(qr/^static \w+ \*?$_\s*\(/m) }
          qw(buf_init buf_reserve buf_putn buf_free utf8_char_len utf8_count utf8_first_char)
    );
    return ( $header, @seats );
}
my ( $header, @seats ) = _seats_from($raw_header);
is( scalar( grep { defined $_ && index( $header, $_ ) >= 0 } @seats ),
    8, 'eight shipped seats extracted verbatim, each exactly once' );

# Line endings alone must never false-red the premise (Faye
# re-attack: a CRLF header gave 8 defined, 0 substrings, because
# each seat ends "\n" and the header carried "}\r\n"). Stage the
# real header both ways: same eight seats, each a substring of its
# normalised header, byte-identical seats either way.
for my $case ( [ LF => $header ],
    [ CRLF => do { my $c = $header; $c =~ s/\n/\r\n/g; $c } ] )
{
    my ( $name, $staged ) = @$case;
    my ( $norm, @got ) = _seats_from($staged);
    is( scalar( grep { defined $_ && index( $norm, $_ ) >= 0 } @got ),
        8, "$name header: eight seats, each exactly once and a substring" );
    is( join( '', map { defined $_ ? $_ : 'UNDEF' } @got ),
        join( '', map { defined $_ ? $_ : 'UNDEF' } @seats ),
        "$name header: seats byte-identical to the real extraction" );
}

_spew( $source,
        "#include <stdio.h>\n#include <stdlib.h>\n#include <string.h>\n"
      . join( "\n", map { defined $_ ? $_ : '' } @seats )
      . <<'C' );

static void count_case(const char *name, const unsigned char *buf) {
    printf("%s=%lu\n", name, (unsigned long)utf8_count((const char *)buf));
}
static void first_case(const char *name, const unsigned char *buf) {
    Buf b; buf_init(&b);
    utf8_first_char((const char *)buf, &b);
    printf("%s=%lu:", name, (unsigned long)b.len);
    for (size_t i = 0; i < b.len; i++) printf("%02x", (unsigned char)b.data[i]);
    printf("\n");
    buf_free(&b);
}
#define COUNT(name, ...) do { \
    static const unsigned char buf[] = { __VA_ARGS__ }; \
    count_case(name, buf); } while (0)
#define FIRST(name, ...) do { \
    static const unsigned char buf[] = { __VA_ARGS__ }; \
    first_case(name, buf); } while (0)

int main(void) {
    /* Valid controls, byte for byte as before. */
    COUNT("ascii", 'h','e','l','l','o',0,'X','X',0);
    COUNT("empty", 0,'X','X',0);
    COUNT("valid2", 'c','a','f',0xC3,0xA9,0,'X',0);
    COUNT("valid3", 0xE2,0x9C,0x85,'x',0,'X',0);
    COUNT("valid4", 0xF0,0x9F,0x95,0x92,'x',0,'X',0);
    COUNT("mixed", 'a',0xC3,0xA9,0xE2,0x9C,0x85,0xF0,0x9F,0x95,0x92,'z',0,'X',0);
    COUNT("lone_continuations", 0x80,0xBF,'a',0,'X',0);
    COUNT("never_lead", 0xFF,0xFE,0xF8,'a',0,'X',0);

    /* Truncated leads at the terminator: poison stands past the NUL,
       inside the allocation, so the old length answers a bigger
       number deterministically instead of crashing or lucking out. */
    COUNT("trunc2", 'A',0xC3,0,'X','X','X',0);
    COUNT("trunc3", 'A',0xE2,0,'X','X','X','X','X',0);
    COUNT("trunc4", 'A',0xF0,0,'X','X','X','X','X','X',0);
    COUNT("partial3", 'A',0xE2,0x9C,0,'X','X','X','X',0);
    COUNT("partial4_one", 'A',0xF0,0x9F,0,'X','X','X','X','X',0);
    COUNT("partial4_two", 'A',0xF0,0x9F,0x95,0,'X','X','X','X',0);
    COUNT("trunc_only", 0xF0,0,'X','X','X','X','X',0);

    /* Invalid continuations inside the string: one per byte that
       cannot start a complete sequence, nothing swallowed. */
    COUNT("invalid2", 0xC3,'(',0,'X',0);
    COUNT("invalid3_first", 0xE2,'(',0xA1,0,'X',0);
    COUNT("invalid3_second", 0xE2,0x9C,'(',0,'X',0);
    COUNT("invalid4", 0xF0,0x9F,'(',0x92,0,'X',0);
    COUNT("invalid_then_valid", 0xF0,'X',0xC3,0xA9,0,'X',0);

    /* The exact tmux candidate the real-road pin below stages:
       check+AAAA, space, check+F0XYZ = 5 + 1 + 5. */
    COUNT("tmux_candidate",
        0xE2,0x9C,0x85,'A','A','A','A',' ',
        0xE2,0x9C,0x85,0xF0,'X','Y','Z',0,'X',0);

    /* Compact first character: exact bytes, never past the NUL. */
    FIRST("first_ascii", 'a','b',0,'X',0);
    FIRST("first_valid2", 0xC3,0xA9,'x',0,'X',0);
    FIRST("first_valid3", 0xE2,0x9C,0x85,'x',0,'X',0);
    FIRST("first_valid4", 0xF0,0x9F,0x95,0x92,'x',0,'X',0);
    FIRST("first_empty", 0,'X',0);
    FIRST("first_trunc2", 0xC3,0,'X','Y',0);
    FIRST("first_trunc3", 0xE2,0,'X','Y','Z',0);
    FIRST("first_trunc4", 0xF0,0,'X','Y','Z',0);
    FIRST("first_partial4", 0xF0,0x9F,0,'X','Y',0);
    FIRST("first_invalid", 0xF0,'X','Y','Z',0,'X',0);
    FIRST("first_lone_continuation", 0x80,'a',0,'X',0);
    return 0;
}
C

my $exe = File::Spec->catfile( $scratch, 'harness' . $Config::Config{_exe} );
my @cc  = split ' ', $Config::Config{cc};
my ( $cc_out, $cc_err, $cc_rc );
{
    my ( $o, $e ) = capture {
        $cc_rc = system( @cc, "-I$XLIB", $source, '-o', $exe, '-lm' );
    };
    ( $cc_out, $cc_err ) = ( $o, $e );
}
is( $cc_rc, 0, 'harness compiles the shipped seats with the perl compiler' )
  or diag $cc_out . $cc_err;
ok( -e $exe, 'harness binary stands' );

# A Windows C harness writes CRLF (text-mode stdout) and capture
# preserves bytes, so the parse normalises line endings first: a
# bare $ anchor parsed zero cases from CRLF output, probed.
sub _parse_harness {
    my ($out) = @_;
    return _normalise_line_endings($out) =~ /^([a-z0-9_]+)=(\S+)$/gm;
}
is_deeply(
    { _parse_harness("ascii=5\r\nfirst_trunc4=1:f0\r\n") },
    { ascii => '5', first_trunc4 => '1:f0' },
    'CRLF harness output parses whole, never zero cases' );
# The harness result is judged WHOLE (this is a memory-overread
# ticket): a crash or abort after the last line, a non-zero exit,
# stderr noise, a duplicate case, a garbage line or junk after a
# CR inside a line must all red, never green the case cells.
sub _harness_faults {
    my ( $out, $err, $rc, $want_pairs ) = @_;
    my @faults;
    push @faults, 'rc ' . ( defined $rc ? $rc : 'undef' )
      if !defined $rc || $rc != 0;
    push @faults, "stderr: $err" if length( $err // '' );
    my @pairs = _parse_harness( $out // '' );
    push @faults, 'pairs ' . ( @pairs / 2 ) . " want $want_pairs"
      if @pairs / 2 != $want_pairs;
    my %seen;
    for ( my $i = 0; $i < @pairs; $i += 2 ) {
        push @faults, "duplicate $pairs[$i]" if $seen{ $pairs[$i] }++;
    }
    for my $line ( split /\n/, _normalise_line_endings( $out // '' ), -1 ) {
        next if $line eq '';
        push @faults, "unparsed line: $line"
          if $line !~ /^[a-z0-9_]+=\S+$/;
    }
    return @faults;
}
ok( _harness_faults( "ascii=5\n", '', 6,    1 ), 'staged signal death reds' );
ok( _harness_faults( "ascii=5\n", '', 256,  1 ), 'staged non-zero exit reds' );
ok( _harness_faults( "ascii=5\n", "boom\n", 0, 1 ), 'staged stderr noise reds' );
ok( _harness_faults( "ascii=9\nascii=5\n", '', 0, 1 ),
    'staged wrong-then-right duplicate reds' );
ok( _harness_faults( "ascii=5\ngarbage here\n", '', 0, 1 ),
    'staged garbage line reds' );
ok( _harness_faults( "ascii=5\rjunk\n", '', 0, 1 ),
    'staged junk after a CR inside a line reds' );
is_deeply( [ _harness_faults( "ascii=5\r\n", '', 0, 1 ) ], [],
    'clean CRLF result has no faults' );
my %got;
my ( $h_out, $h_err, $h_rc ) = ( '', '', undef );
if ( -e $exe ) {
    ( $h_out, $h_err ) = capture { $h_rc = system { $exe } $exe };
    %got = _parse_harness($h_out);
}
is( $h_rc, 0, 'harness exited 0, no crash or signal after printing' );
is( $h_err, '', 'harness stderr is empty' );
is_deeply( [ _harness_faults( $h_out, $h_err, $h_rc, 32 ) ], [],
    'harness judged whole: 32 pairs, no duplicate, every line parses' );

my %want = (
    ascii                   => 5,
    empty                   => 0,
    valid2                  => 4,
    valid3                  => 2,
    valid4                  => 2,
    mixed                   => 5,
    lone_continuations      => 3,
    never_lead              => 4,
    trunc2                  => 2,
    trunc3                  => 2,
    trunc4                  => 2,
    partial3                => 3,
    partial4_one            => 3,
    partial4_two            => 4,
    trunc_only              => 1,
    invalid2                => 2,
    invalid3_first          => 3,
    invalid3_second         => 3,
    invalid4                => 4,
    invalid_then_valid      => 3,
    tmux_candidate          => 11,
    first_ascii             => '1:61',
    first_valid2            => '2:c3a9',
    first_valid3            => '3:e29c85',
    first_valid4            => '4:f09f9592',
    first_empty             => '0:',
    first_trunc2            => '1:c3',
    first_trunc3            => '1:e2',
    first_trunc4            => '1:f0',
    first_partial4          => '1:f0',
    first_invalid           => '1:f0',
    first_lone_continuation => '1:80',
);
for my $name ( sort keys %want ) {
    is( $got{$name}, $want{$name}, "bounded length: $name exact" );
}

# ---------------------------------------------------------------------
# Census: one seat derives a length from lead-byte masks, and it is
# the helper the harness above judges. The detector is held to a
# staged offender first, so an empty result is not vacuous.
# ---------------------------------------------------------------------

# The detector flags the constants and shifts a lead-only length is
# built from, in any spelling, not one house style: lead thresholds
# and masks in hex (any operator, either operand order, multi-line,
# macro or char literal), the same values in decimal next to a
# comparison or mask, octal and binary forms, a 3/4/5-bit right
# shift of a byte (the two named hex-digit tables excepted), and the
# library length calls. Comments and #line directives are blanked
# first, newlines kept, so a mention or a generated line number is
# not an offender; #define lines stay, a macro threshold is a seat.
# Honest limit: a bare 256-entry length table, a threshold hidden in
# a variable initialised from arithmetic, or a table renamed to a
# hex-digit name carry none of these marks and are out of reach of a
# text census; the hostile read owns those, this pin does not claim
# them.
sub _lead_mask_lines {
    my ( $name, $text ) = @_;
    $text = _normalise_line_endings($text);
    $text =~ s{/\*.*?\*/}{ my $c = $&; $c =~ s/[^\n]//g; $c }gse;
    $text =~ s{//[^\n]*}{}g;
    $text =~ s{^[ \t]*#[ \t]*(?:line|include)\b[^\n]*}{}gm;
    $text =~ s{\b(?:digits|hexd)\s*\[[^\n;]*?>>\s*4\s*\]}{HEX_DIGIT}g;
    my $dec = qr/(?:192|193|194|223|224|239|240|244|245|248)/;
    my @patterns = (
        qr/\b0[xX](?:C0|C1|C2|DF|E0|EF|F0|F4|F5|F8)(?:[uUlL]+)?\b/i,
        qr/'\\x(?:C0|C1|C2|DF|E0|EF|F0|F4|F5|F8)'/i,
        qr/\b0(?:300|301|302|337|340|357|360|364|365|370)(?:[uUlL]+)?\b/,
        qr/\b0[bB](?:11000000|11000010|11011111|11100000|11101111|11110000|11110100|11111000)(?:[uUlL]+)?\b/,
        qr/(?:&|==|!=|<=|>=|<|>)\s*$dec\b/,
        qr/\b$dec\s*(?:==|!=|<=|>=|<|>)/,
        qr/\bcase\s+$dec\b/,
        qr/>>\s*[345]\b/,
        qr{/\s*(?:16|32)\b},
        qr/\b(?:mbrlen|mblen|UTF8SKIP|utf8_skip|__builtin_clz\w*)\s*\(/,
    );
    my %seen;
    my @hits;
    my @lines = split /\n/, $text, -1;
    for my $pattern (@patterns) {
        while ( $text =~ /$pattern/g ) {
            my $line = 1 + ( substr( $text, 0, $-[0] ) =~ tr/\n// );
            next if $seen{$line}++;
            push @hits, "$name:$line: $lines[ $line - 1 ]";
        }
    }
    return @hits;
}

my %staged_shapes = (
    mask            => "if ((*s & 0xF0) == 0xE0) return 3;\n",
    less_than       => "if (*s < 0xE0) return 2;\n",
    at_least_c0     => "if (*s >= 0xC0) return 2;\n",
    greater_df      => "if (*s > 0xDF) return 3;\n",
    multi_line      => "if (*s >=\n        0xF0)\n    return 4;\n",
    reversed        => "if (0xE0 <= *s) return 3;\n",
    shift_compare   => "if ((*s >> 4) == 14) return 3;\n",
    shift_switch    => "switch (*s >> 4) { case 14: return 3; }\n",
    shift_table     => "return lead_len[*s >> 4];\n",
    decimal_mask    => "if ((*s & 240) == 224) return 3;\n",
    decimal_multi   => "if (*s <\n        224) return 2;\n",
    macro_threshold => "#define LEAD3 0xE0\nif (*s >= LEAD3) return 3;\n",
    char_literal    => "if (*s >= '\\xE0') return 3;\n",
    binary_mask     => "if ((*s & 0b11110000) == 0b11100000) return 3;\n",
    division        => "if (*s / 16 == 14) return 3;\n",
    library_length  => "return mbrlen(s, 4, NULL);\n",
);
for my $shape ( sort keys %staged_shapes ) {
    cmp_ok( scalar _lead_mask_lines( 'staged.c', $staged_shapes{$shape} ),
        '>=', 1, "census detector reds a staged $shape lead-only length" );
}
is_deeply(
    [   _lead_mask_lines(
            'clean.c',
            "tail[t++] = 0x80;\n"
              . "out[i] = hexd[byte >> 4];\n"
              . "hex[i] = digits[output[index] >> 4];\n"
              . "#line 239 \"generated.xs\"\n"
              . "/* a comment naming 0xE0 is not a seat */\n"
              . "if (*s < 0x80) return 1;\n"
        )
    ],
    [],
    'census detector stays clean on the tail, hex digits, line numbers and comments'
);

cmp_ok(
    scalar _lead_mask_lines( 'staged-crlf.c',
        "if (*s >=\r\n        0xF0)\r\n    return 4;\r\n" ),
    '>=', 1, 'census detector reds a staged CRLF lead-only length' );

# Same CRLF road as the harness: the helper/encode strip below
# anchors on "\n}\n", so a CRLF checkout must be normalised first
# or both seats read as missing and the census false-reds.
my $engine = _normalise_line_endings(
    _slurp( File::Spec->catfile( $XLIB, 'Ps1Engine.h' ) ) );
my ($helper) = $engine =~ /(static size_t utf8_char_len\b.*?\n\}\n)/s;
ok( $helper, 'utf8_char_len stands in Ps1Engine.h' );
my ($encode) = $engine =~ /(static void json_put_utf8\b.*?\n\}\n)/s;
ok( $encode, 'json_put_utf8 encode seat stands, named and stripped' );
my $engine_rest = $engine;
$engine_rest =~ s/\Q$helper\E// if $helper;
$engine_rest =~ s/\Q$encode\E// if $encode;

my @offenders = _lead_mask_lines( 'Ps1Engine.h outside utf8_char_len', $engine_rest );
opendir my $dh, $XLIB or die $!;
my @sources = grep { /\.(?:h|xs|c)$/ && $_ ne 'Ps1Engine.h' } readdir $dh;
closedir $dh;
cmp_ok( scalar @sources, '>=', 8, 'census covers the whole xlib C surface' );
for my $file ( sort @sources ) {
    push @offenders,
      _lead_mask_lines( $file, _slurp( File::Spec->catfile( $XLIB, $file ) ) );
}
is_deeply( \@offenders, [],
    'no length is taken from a lead byte anywhere but the judged helper' )
  or diag join "\n", @offenders;

# ---------------------------------------------------------------------
# The real tmux road. Alpha renders check+AAAA (5), beta check plus a
# raw invalid F0XYZ icon (5, one per byte). The candidate is exactly
# 11: at width 11 beta stands on top, at width 10 it must overflow.
# The old length counted the candidate as 8 and kept beta on top at
# width 10, so the boundary decides without any heap in the answer.
# ---------------------------------------------------------------------

my $home = Local::WebSocketProbe::make_home();
make_path( File::Spec->catdir( $home, 'work' ) );
my @roots = grep { -d } map { "$home/$_" } qw(projects src work);
require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::Config;
require Developer::Dashboard::IndicatorStore;
my $paths = Developer::Dashboard::PathRegistry->new(
    home            => $home,
    cwd             => File::Spec->catdir( $home, 'work' ),
    workspace_roots => \@roots,
    project_roots   => \@roots,
);
my $config = Developer::Dashboard::Config->for_path_config($paths);
my $global = $config->load_global;
$global->{collectors} = [
    {   name      => 'alpha',
        command   => 'true',
        cwd       => 'home',
        interval  => 60,
        indicator => { name => 'alpha', icon => 'AAAA', priority => 1 },
    },
    {   name      => 'beta',
        command   => 'true',
        cwd       => 'home',
        interval  => 60,
        indicator => { name => 'beta', icon => 'ICONPLACEHOLDER714', priority => 1 },
    },
];
$config->save_global($global);
my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
$store->sync_collectors( $config->collectors );

# Status ok for both, through the records the helper reads, then the
# placeholder becomes raw invalid bytes in every file that carries it
# (config and record alike), the cloned-repository shape: the C JSON
# reader copies raw bytes, so this is what a hostile config stages.
require Developer::Dashboard::JSON;
for my $name (qw(alpha beta)) {
    my ($file) = grep { -f }
      map { File::Spec->catfile( $_, $name, 'status.json' ) } $paths->indicators_roots;
    die "no indicator record for $name" if !$file;
    my $rec = Developer::Dashboard::JSON::json_decode( _slurp($file) );
    $rec->{status} = 'ok';
    _spew( $file, Developer::Dashboard::JSON::json_encode($rec) );
}
my $replaced = 0;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $_;
            my $data = _slurp($_);
            return if $data !~ /ICONPLACEHOLDER714/;
            $data =~ s/ICONPLACEHOLDER714/\xF0XYZ/g;
            _spew( $_, $data );
            $replaced++;
        },
    },
    $home
);
cmp_ok( $replaced, '>=', 1, 'raw invalid icon staged in the files the helper reads' );

my $HELPER   = File::Spec->catfile( $REPO, 'share', 'private-cli', 'ps1' );
my $PATH_SEP = $Config::Config{path_sep};

# Proof 1405, Windows: list-form system() under Capture::Tiny
# refused to spawn perl.exe at all ("Can't spawn ... Inappropriate
# I/O control operation", raw 65280, empty output) - the helper
# never ran, so neither the 714 product nor the 585 backslash
# dirname defect was even reached. In that same run the fixture
# init through Local::NativeCommand's bounded road (GoRoutine
# spawn, output to files, no Perl win32 system, no Capture::Tiny
# handle dance) had already succeeded on that leg, and the
# compiler and harness spawns had succeeded too. The helper now
# runs that established bounded road, exactly as make_home runs
# init: single-quoted argv, timeout, exit code judged. The
# process also stands in the staged work directory, never the
# checkout, so a dirname walk that falls back to "." (585, still
# unmerged) finds no repository and cannot add a git segment to
# a width pin that judges UTF-8 counting only.
# One quote shape for both roads the bounded runner takes: POSIX
# sh and Local::NativeCommand's Windows tokeniser. The POSIX-only
# backslash sequence corrupts an apostrophe on the Windows parser
# (a bare backslash is literal there, so O'Brien arrived as
# O\'Brien and the helper was handed a directory that does not
# exist); closing the single quotes and carrying the apostrophe
# in double quotes is exact on both, judged by the cells below,
# never asserted from memory.
sub _quote_arg { my ($v) = @_; $v =~ s/'/'"'"'/g; return "'$v'" }

my $TRICKY = q{C:\Users\O'Brien\Temp work $HOME ; & | work};
my $win_plan = parse_posix_command( 'prog ' . _quote_arg($TRICKY), { windows => 1 } );
is_deeply( $win_plan->{steps}[0]{stages}[0]{argv}, [ 'prog', $TRICKY ],
    'apostrophe, spaces, dollar and shell separators exact on the Windows parser' );
# The real-road echo carries the path-shaped half (apostrophe,
# spaces, dollar, backslashes); separators are judged on the
# parser above, where a command could actually split.
my $TRICKY_PATH = q{C:\Users\O'Brien\Temp work $HOME\work};
my ( $echo_out, $echo_err, $echo_exit ) = run_shell_command(
    join( ' ', map { _quote_arg($_) } ( $^X, '-e', q{print $ARGV[0]}, $TRICKY_PATH ) ),
    { timeout => 30 } );
is( $echo_exit, 0, 'quoted echo exits clean on the real bounded road' );
is( $echo_err, '', 'quoted echo writes no stderr' );
is( $echo_out, $TRICKY_PATH, 'the same argument arrives byte-exact through the real road' );

sub _run_ps1_in {
    my ( $work, @args ) = @_;
    my $command = join ' ',
      map { _quote_arg($_) } ( $^X, $HELPER, '--cwd', $work, @args );
    my $orig = getcwd() or die "getcwd: $!";
    my ( $out, $err, $exit, $timed_out );
    {
        local $ENV{HOME} = $home;
        local $ENV{DEVELOPER_DASHBOARD_REPO_LIB} = File::Spec->catdir( $REPO, 'lib' );
        local $ENV{PERL5LIB} = join $PATH_SEP,
          File::Spec->catdir( $REPO, 'blib', 'lib' ),
          File::Spec->catdir( $REPO, 'blib', 'arch' ),
          File::Spec->catdir( $REPO, 'lib' ),
          ( $ENV{PERL5LIB} || '' );
        chdir $work or die "chdir $work: $!";
        ( $out, $err, $exit, $timed_out ) =
          run_shell_command( $command, { timeout => 60 } );
        chdir $orig or die "chdir $orig: $!";
    }
    $err = ( $err // '' ) . " [timed out]" if $timed_out;
    return ( $out // '', $err // '', $timed_out ? -1 : $exit );
}

sub _run_ps1 {
    return _run_ps1_in( File::Spec->catdir( $home, 'work' ), @_ );
}

my $check = "\xE2\x9C\x85";
my ( $top11, $err11, $raw11 ) =
  _run_ps1( '--mode', 'tmux-status-top', '--width', '11' );
is( $raw11, 0, 'tmux width 11 helper exits clean' ) or diag $err11;
is( $err11, '', 'tmux width 11 helper writes no stderr' );
is( $top11, "$check" . "AAAA $check\xF0XYZ",
    'width 11: the exact 11-count candidate stands whole on top' );

my ( $top10, $err10, $raw10 ) =
  _run_ps1( '--mode', 'tmux-status-top', '--width', '10' );
is( $raw10, 0, 'tmux width 10 helper exits clean' ) or diag $err10;
is( $err10, '', 'tmux width 10 helper writes no stderr' );
is( $top10, $check . 'AAAA',
    'width 10: invalid bytes count one each, so beta overflows off the top' );

my ( $bottom10, $errb, $rawb ) =
  _run_ps1( '--mode', 'tmux-status-bottom', '--width', '10' );
is( $rawb, 0, 'tmux bottom helper exits clean' ) or diag $errb;
is( $errb, '', 'tmux bottom helper writes no stderr' );
like( $bottom10, qr/^\Q$check\E\xF0XYZ /,
    'width 10: beta stands first on the bottom line, bytes unaltered' );

# The apostrophe reaches the helper itself, not only a parser: a
# staged work directory whose name carries one (the Windows temp
# profile shape) must give the same exact width answer, cleanly.
my $apos_work = File::Spec->catdir( $home, q{O'Brien work} );
make_path($apos_work);
my ( $top_apos, $err_apos, $raw_apos ) =
  _run_ps1_in( $apos_work, '--mode', 'tmux-status-top', '--width', '11' );
is( $raw_apos, 0, 'helper exits clean from an apostrophe work directory' )
  or diag $err_apos;
is( $err_apos, '', 'helper writes no stderr from an apostrophe work directory' );
is( $top_apos, "$check" . "AAAA $check\xF0XYZ",
    'width 11 exact from an apostrophe work directory' );

done_testing();

__END__

=head1 NAME

t/1250-issue714-utf8-bounded-length.t - C ps1 UTF-8 length bounded by continuations and NUL

=head1 PURPOSE

Pins issue 714: utf8_char_len in xlib/Ps1Engine.h must bound a
character length by the continuation bytes actually present and by
the NUL terminator, a truncated or invalid sequence counting 1, so
utf8_count and utf8_first_char never read past the string and width
decisions are exact.

=head1 WHY IT EXISTS

A truncated UTF-8 collector label from a repository config made the
tmux width count walk past the terminator into heap, proven under
AddressSanitizer. A crash pin would be heap-dependent; staged poison
past the NUL makes the old length answer a named wrong number every
run, on every leg, without AddressSanitizer.

=head1 WHEN TO USE

On every proof run. The harness compiles the real header with the
perl compiler, so Windows, macOS and Linux all judge the same cases;
a skipped leg is never a pass.

=head1 HOW TO USE

prove -Iblib/lib -Iblib/arch -Ilib t/1250-issue714-utf8-bounded-length.t

=head1 WHAT USES IT

The Jenkins proof legs, the cross-pair pin attack and the pair
hostile read for issue 714, and the security re-scan that closes the
585 pre-existing finding by evidence.

=head1 EXAMPLES

A buffer holding A, a lone F0, the NUL and staged poison counts
exactly 2; an invalid F0XYZ icon counts one per byte, so at width 10
the 11-count tmux candidate overflows and at width 11 it stands.

=cut
