#!/usr/bin/env perl
use strict;
use warnings;

use Capture::Tiny qw(capture);
use ExtUtils::CBuilder;
use File::Path qw(make_path);
use File::Spec;
use File::Temp ();
use Test::More;

use FindBin qw($Bin);

my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $WORK = File::Temp->newdir( CLEANUP => 1 );
my $SOURCE = File::Spec->catfile( "$WORK", 'issue714_utf8_probe.c' );
my $OBJECT = File::Spec->catfile( "$WORK", 'issue714_utf8_probe.o' );
my $PROGRAM = File::Spec->catfile( "$WORK", 'issue714_utf8_probe' );
$PROGRAM .= '.exe' if $^O eq 'MSWin32';

my $source = <<'C_SOURCE';
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include "Utf8Bounds.h"
typedef struct { char *data; size_t len; size_t cap; } Buf;
/* Initialize the bounded copy buffer.
 * Input: b points to writable buffer storage.
 * Output: b is empty and ready to receive bytes.
 */
static void buf_init(Buf *b) { b->data = NULL; b->len = 0; b->cap = 0; }
/* Append n bytes to the bounded copy buffer.
 * Input: b is writable; s points to n readable bytes.
 * Output: b contains the appended bytes and a trailing NUL.
 */
static void buf_putn(Buf *b, const char *s, size_t n) {
    size_t needed = b->len + n + 1;
    if (needed > b->cap) {
        size_t capacity = b->cap ? b->cap : 16;
        while (capacity < needed) capacity *= 2;
        char *data = (char *)realloc(b->data, capacity);
        if (!data) abort();
        b->data = data;
        b->cap = capacity;
    }
    memcpy(b->data + b->len, s, n);
    b->len += n;
    b->data[b->len] = '\0';
}
/* Release buffer storage and restore its empty state.
 * Input: b points to an initialized buffer.
 * Output: allocated storage is freed and b is empty.
 */
static void buf_free(Buf *b) { free(b->data); buf_init(b); }
#else
#include <sys/stat.h>
typedef struct stat Stat_t;
#include "Ps1Engine.h"
#endif

static int decode_hex(const char *text, unsigned char *bytes, size_t capacity) {
    size_t length = strlen(text);
    if (length % 2 || length / 2 + 5 > capacity) return 0;
    for (size_t i = 0; i < length; i += 2) {
        unsigned int value = 0;
        if (sscanf(text + i, "%2x", &value) != 1) return 0;
        bytes[i / 2] = (unsigned char)value;
    }
    bytes[length / 2] = 0;
    return 1;
}

int main(int argc, char **argv) {
    if (argc >= 3 && strcmp(argv[1], "render") == 0) {
#ifndef _WIN32
        return ps1_run(argv + 2, argc - 2);
#else
        return 2;
#endif
    }
    if (argc == 2 && strcmp(argv[1], "surface") == 0) {
        for (unsigned int lead = 1; lead <= 255; lead++) {
            unsigned char valid[5] = { (unsigned char)lead, 0x80, 0x80, 0x80, 0 };
            unsigned char truncated[2] = { (unsigned char)lead, 0 };
            if (lead == 0xE0) valid[1] = 0xA0;
            if (lead == 0xED) valid[1] = 0x9F;
            if (lead == 0xF0) valid[1] = 0x90;
            printf("%02X %zu %zu\n", lead,
                utf8_char_len(valid), utf8_char_len(truncated));
        }
        return 0;
    }
    if (argc == 3 && strcmp(argv[1], "probe") == 0) {
        unsigned char bytes[4096] = { 0 };
        if (!decode_hex(argv[2], bytes, sizeof bytes)) return 2;
        size_t input_length = strlen(argv[2]) / 2;
        bytes[input_length + 1] = 0x41;
        bytes[input_length + 2] = 0x42;
        bytes[input_length + 3] = 0x43;
        bytes[input_length + 4] = 0;
        size_t first_length = utf8_char_len(bytes);
        size_t count = utf8_count((const char *)bytes);
        unsigned char compact[5] = { 0 };
        size_t compact_length = utf8_first_char_copy((const char *)bytes,
            (char *)compact, sizeof compact);
        Buf first;
        buf_init(&first);
        if (utf8_first_char_len((const char *)bytes))
            buf_putn(&first, (const char *)bytes, utf8_first_char_len((const char *)bytes));
        printf("%zu %zu %zu %zu", first_length, count, first.len, compact_length);
        for (size_t i = 0; i < first.len; i++) printf(" %02X", (unsigned char)first.data[i]);
        printf(" |");
        for (size_t i = 0; i < compact_length; i++) printf(" %02X", compact[i]);
        putchar('\n');
        buf_free(&first);
        return 0;
    }
    if (argc == 4 && strcmp(argv[1], "width") == 0) {
        unsigned char bytes[4096] = { 0 };
        if (!decode_hex(argv[2], bytes, sizeof bytes)) return 2;
        size_t input_length = strlen(argv[2]) / 2;
        bytes[input_length + 1] = 0x41;
        bytes[input_length + 2] = 0x42;
        bytes[input_length + 3] = 0x43;
        bytes[input_length + 4] = 0;
        size_t count = utf8_count((const char *)bytes);
        printf("%d %zu\n", (double)count > atof(argv[3]), count);
        return 0;
    }
    if (argc == 2 && strcmp(argv[1], "first-nul") == 0) {
        unsigned char bytes[] = { 0xF0, 0, 'X', 'Y', 0 };
        Buf first;
        buf_init(&first);
#ifndef _WIN32
        utf8_first_char((const char *)bytes, &first);
#else
        char compact[5] = { 0 };
        size_t compact_length = utf8_first_char_copy((const char *)bytes, compact, sizeof compact);
        if (compact_length) buf_putn(&first, compact, compact_length);
#endif
        printf("%zu", first.len);
        for (size_t i = 0; i < first.len; i++) printf(" %02X", (unsigned char)first.data[i]);
        putchar('\n');
        buf_free(&first);
        return 0;
    }
    if (argc == 2 && strcmp(argv[1], "copy-bounds") == 0) {
        char out[2] = { 'X', 'X' };
        size_t too_small = utf8_first_char_copy("A", out, 1);
        size_t empty = utf8_first_char_copy("", out, sizeof out);
        size_t copied = utf8_first_char_copy("A", out, sizeof out);
        printf("%zu %zu %zu %02X %02X\n", too_small, empty, copied,
            (unsigned char)out[0], (unsigned char)out[1]);
        return 0;
    }
    if (argc == 2 && strcmp(argv[1], "decode-bounds") == 0) {
        char accepted[8183];
        char rejected[8185];
        unsigned char bytes[4096] = { 0 };
        memset(accepted, '4', sizeof accepted - 1);
        accepted[sizeof accepted - 1] = '\0';
        memset(rejected, '4', sizeof rejected - 1);
        rejected[sizeof rejected - 1] = '\0';
        int fits = decode_hex(accepted, bytes, sizeof bytes);
        int overflows = decode_hex(rejected, bytes, sizeof bytes);
        printf("%d %d\n", fits, overflows);
        return 0;
    }
    return 2;
}
C_SOURCE

open my $source_fh, '>', $SOURCE or die "write C probe $SOURCE: $!";
print {$source_fh} $source or die "write C probe source: $!";
close $source_fh or die "close C probe source: $!";

my $builder = ExtUtils::CBuilder->new( quiet => 1 );
my $object = $builder->compile(
    source      => $SOURCE,
    object_file => $OBJECT,
    include_dirs => [ File::Spec->catdir( $REPO, 'xlib' ) ],
);
my $program = $builder->link_executable( objects => [$object], exe_file => $PROGRAM );
my $compile_message = $^O eq 'MSWin32'
    ? 'the shared UTF-8 bounds header compiles into the focused Windows probe'
    : 'the product Ps1Engine header compiles into the focused probe';
ok( -x $program, $compile_message );

# _run_probe($args...)
# Runs the temporary probe against functions compiled directly from
# xlib/Ps1Engine.h and returns its space-delimited result fields.
# Input: probe mode and optional hex byte string.
# Output: an array reference of stdout fields; command failures die.
sub _run_probe {
    my (@args) = @_;
    my ( $stdout, $stderr, $exit ) = capture {
        system( $program, @args );
    };
    die "probe failed ($exit): $stderr" if !defined $exit || $exit != 0;
    chomp $stdout;
    return [ split /\s+/, $stdout ];
}

# _run_render($home, $repo)
# Runs the actual C tmux-status renderer against a repository config
# containing an invalid final UTF-8 lead byte and returns raw output.
# Input: temporary home and repository paths.
# Output: stdout bytes, stderr bytes, and exit code.
sub _run_render {
    my ( $home, $repo ) = @_;
    local $ENV{HOME} = $home;
    delete @ENV{ grep { /\A(?:DD_|DEVELOPER_DASHBOARD_)/ } keys %ENV };
    my ( $stdout, $stderr, $exit ) = capture {
        system( $program, 'render', '--cwd', $repo, '--mode', 'tmux-status-top', '--width', '244' );
    };
    return ( $stdout, $stderr, $exit );
}

my $surface = _run_probe('surface');
is( scalar @{$surface}, 255 * 3,
    'enumerates every non-NUL byte as a lead, with valid and truncated lengths' );
for my $lead ( 1 .. 255 ) {
    my $valid_length =
        $lead <= 0x7F ? 1
      : $lead >= 0xC2 && $lead <= 0xDF ? 2
      : $lead >= 0xE0 && $lead <= 0xEF ? 3
      : $lead >= 0xF0 && $lead <= 0xF4 ? 4
      : 1;
    my $offset = ( $lead - 1 ) * 3;
    is( hex( $surface->[$offset] ), $lead, sprintf( 'lead byte 0x%02X is enumerated', $lead ) );
    is( $surface->[$offset + 1], $valid_length,
        sprintf( 'lead byte 0x%02X consumes a complete valid scalar', $lead ) );
    is( $surface->[$offset + 2], 1,
        sprintf( 'lead byte 0x%02X stops at the NUL when truncated', $lead ) );
}

for my $case (
    [ 'ASCII',                '41',         1, 1, 1, '41' ],
    [ 'two-byte lower bound', 'C280',       2, 1, 2, 'C2 80' ],
    [ 'two-byte upper bound', 'DFBF',       2, 1, 2, 'DF BF' ],
    [ 'three-byte lower',     'E0A080',     3, 1, 3, 'E0 A0 80' ],
    [ 'before surrogates',    'ED9FBF',     3, 1, 3, 'ED 9F BF' ],
    [ 'four-byte lower',      'F0908080',   4, 1, 4, 'F0 90 80 80' ],
    [ 'Unicode upper bound',  'F48FBFBF',   4, 1, 4, 'F4 8F BF BF' ],
    [ 'truncated two-byte',   'C2',         1, 1, 1, 'C2' ],
    [ 'truncated three-byte', 'E180',       1, 2, 1, 'E1' ],
    [ 'truncated four-byte',  'F19080',     1, 3, 1, 'F1' ],
    [ 'bad two-byte tail',    'C241',       1, 2, 1, 'C2' ],
    [ 'bad three-byte tail',  'E18041',     1, 3, 1, 'E1' ],
    [ 'bad four-byte tail',   'F1808041',   1, 4, 1, 'F1' ],
    [ 'overlong three-byte', 'E08080',     1, 3, 1, 'E0' ],
    [ 'surrogate sequence',  'EDA080',     1, 3, 1, 'ED' ],
    [ 'overlong four-byte',  'F0808080',   1, 4, 1, 'F0' ],
    [ 'above Unicode range', 'F4908080',   1, 4, 1, 'F4' ],
    [ 'invalid lead',        'FF',         1, 1, 1, 'FF' ],
) {
    my ( $label, $hex, $length, $count, $first_length, $first_hex ) = @{$case};
    my $got = _run_probe( 'probe', $hex );
    is( $got->[0], $length, "$label: first scalar length is bounded and valid" );
    is( $got->[1], $count, "$label: invalid bytes each count once" );
    is( $got->[2], $first_length, "$label: first-character copy stops at the terminator" );
    is( $got->[3], $first_length, "$label: shared compact copy reports its byte count" );
    my $separator = 4;
    $separator++ while $separator <= $#{$got} && $got->[$separator] ne '|';
    is( join( ' ', @{$got}[ 4 .. $separator - 1 ] ), $first_hex,
        "$label: first-character bytes match the complete first scalar" );
    is( join( ' ', @{$got}[ $separator + 1 .. $#{$got} ] ), $first_hex,
        "$label: compact production helper copies the same first scalar" );
}

my $nul = _run_probe('first-nul');
is_deeply( $nul, [ 1, 'F0' ],
    'compact first-character copying never includes bytes after an embedded NUL' );
my $copy_bounds = _run_probe('copy-bounds');
is_deeply( $copy_bounds, [ 0, 0, 1, '41', '00' ],
    'portable compact copy rejects insufficient capacity and empty input, then NUL-terminates a successful copy' );
my $decode_bounds = _run_probe('decode-bounds');
is_deeply( $decode_bounds, [ 1, 0 ],
    'hex probe input reserves space for the terminator and four sentinel bytes' );

# _engine_source_paths($xlib)
# Enumerate maintained C and header sources for the UTF-8 census.
# Input: an xlib directory path.
# Output: sorted paths to maintained C and header source files.
sub _engine_source_paths {
    my ($xlib) = @_;
    opendir my $xlib_fh, $xlib or die "open xlib directory $xlib: $!";
    my @names = sort grep { /\.(?:c|h)\z/ && $_ ne 'HtmlEscape.c' } readdir $xlib_fh;
    closedir $xlib_fh or die "close xlib directory $xlib: $!";
    return [ map { File::Spec->catfile( $xlib, $_ ) } @names ];
}

my $fixture_root = File::Spec->catdir( "$WORK", 'xlib-fixture' );
my $space_fixture = File::Spec->catdir( "$WORK", 'xlib fixture with spaces' );
for my $fixture_dir ( $fixture_root, $space_fixture ) {
    make_path($fixture_dir);
    for my $name (qw(engine.c engine.h HtmlEscape.c)) {
        my $path = File::Spec->catfile( $fixture_dir, $name );
        open my $fixture_fh, '>', $path or die "write $path: $!";
        print {$fixture_fh} "/* $name */\n" or die "write $path: $!";
        close $fixture_fh or die "close $path: $!";
    }
}
my $plain_sources = _engine_source_paths($fixture_root);
is_deeply( [ map { File::Spec->abs2rel( $_, $fixture_root ) } @{$plain_sources} ],
    [qw(engine.c engine.h)],
    'the source census excludes generated HtmlEscape.c after a build' );
my $space_sources = _engine_source_paths($space_fixture);
is_deeply( [ map { File::Spec->abs2rel( $_, $space_fixture ) } @{$space_sources} ],
    [qw(engine.c engine.h)],
    'the source census handles xlib paths containing spaces and excludes generated output' );

my $readme_path = File::Spec->catfile( $REPO, 'README.md' );
if ( -f $readme_path ) {
    open my $readme_fh, '<:raw', $readme_path or die "read $readme_path: $!";
    local $/;
    my $readme_source = <$readme_fh>;
    close $readme_fh or die "close $readme_path: $!";
    unlike( $readme_source, qr/\[UTF-8 prompt labels\]\(doc\/issue-714-utf8-labels\.md\)/,
        'the generated README does not carry a manual-only Markdown link absent from the canonical POD' );
}

my $workflow_path = File::Spec->catfile( $REPO, '.github', 'workflows', 'issue-714-native-utf8.yml' );
if ( -f $workflow_path ) {
    open my $workflow_fh, '<:raw', $workflow_path or die "read $workflow_path: $!";
    local $/;
    my $workflow_source = <$workflow_fh>;
    close $workflow_fh or die "close $workflow_path: $!";
    like( $workflow_source, qr/github\.event\.pull_request\.head\.ref\s*==\s*['"](?:test\/issue714-utf8-bounded-length|codex\/issue-714-clean)['"]|github\.event\.pull_request\.head\.ref\s+in\s+\[[^\]]*['"](?:test\/issue714-utf8-bounded-length|codex\/issue-714-clean)['"]/,
        'the native proof workflow admits the actual Issue 714 pull request source branch' );
    like( $workflow_source, qr/github\.event\.pull_request\.head\.ref\s*==\s*['"]codex\/issue-714-clean['"]|github\.event\.pull_request\.head\.ref\s+in\s+\[[^\]]*['"]codex\/issue-714-clean['"]/,
        'the native proof workflow admits the isolated Issue 714 branch' );
}

my $header = File::Spec->catfile( $REPO, 'xlib', 'Ps1Engine.h' );
open my $header_fh, '<:raw', $header or die "read $header: $!";
local $/;
my $header_source = <$header_fh>;
close $header_fh or die "close $header: $!";
my $bounds_path = File::Spec->catfile( $REPO, 'xlib', 'Utf8Bounds.h' );
open my $bounds_fh, '<:raw', $bounds_path or die "read $bounds_path: $!";
my $bounds_source = <$bounds_fh>;
close $bounds_fh or die "close $bounds_path: $!";
my @engine_sources = @{ _engine_source_paths( File::Spec->catdir( $REPO, 'xlib' ) ) };
my $engine_source = '';
for my $engine_path (@engine_sources) {
    open my $engine_fh, '<:raw', $engine_path or die "read $engine_path: $!";
    $engine_source .= "\n/* FILE: $engine_path */\n" . <$engine_fh>;
    close $engine_fh or die "close $engine_path: $!";
}
is( scalar @engine_sources, 7, 'source census enumerates all C and header files in xlib' );
my $skill_entries_body = $engine_source =~ /\bstatic\s+SkillEntry\s*\*installed_skill_entries\([^)]*\)\s*\{(.*?)^\}/ms
    ? $1
    : '';
my @skill_root_initialisers = $skill_entries_body =~ /entries\s*\[\s*idx\s*\]\s*\.\s*skill_root\s*=\s*xstrdup\(root\)/g;
is( scalar @skill_root_initialisers, 1,
    'installed skill entry duplicates its owned root only once' );
my $makefile_path = File::Spec->catfile( $REPO, 'Makefile.PL' );
open my $makefile_fh, '<:raw', $makefile_path or die "read $makefile_path: $!";
my $makefile_source = <$makefile_fh>;
close $makefile_fh or die "close $makefile_path: $!";
like( $makefile_source, qr/'xlib\/HtmlEscape\.c'\s*=>\s*'[^']*xlib\/Utf8Bounds\.h'/,
    'generated XS C depends on the shared UTF-8 bounds header' );
like( $makefile_source, qr/'xlib\/HtmlEscape\$\(OBJ_EXT\)'\s*=>\s*'[^']*xlib\/Utf8Bounds\.h'/,
    'the native XS object depends on the shared UTF-8 bounds header' );
my @length_calls = $bounds_source =~ /\butf8_char_len\s*\(/g;
my @engine_length_calls = $engine_source =~ /\butf8_char_len\s*\(/g;
is( scalar @length_calls, 3,
    'Utf8Bounds.h has one lead-length definition and only the count and first-character callers' );
is( scalar @engine_length_calls, 3,
    'engine-wide census finds no second utf8_char_len definition or call site' );
my $without_length_definition = $bounds_source;
$without_length_definition =~ s/\bstatic\s+size_t\s+utf8_char_len\s*\([^)]*\)\s*\{.*?^\}//ms;
my @remaining_length_calls = $without_length_definition =~ /\butf8_char_len\s*\(/g;
is( scalar @remaining_length_calls, 2,
    'source census leaves exactly the centralized count and first-character callers' );
my $length_body = $bounds_source =~ /\bstatic\s+size_t\s+utf8_char_len\s*\([^)]*\)\s*\{(.*?)^\}/ms
  ? $1
  : '';
ok( $length_body ne '', 'source census finds the central UTF-8 length helper body' );
like( $header_source, qr/utf8_first_char_copy\(s,\s*first,\s*sizeof first\)/,
    'Ps1Engine first-character copying uses the tested portable bounded copy helper' );
my @lead_masks = $engine_source =~ /(?:\*\s*)?[A-Za-z_]\w*\s*&\s*0x(?:C0|E0|F0|F8)\b/gi;
my @body_lead_masks = $length_body =~ /(?:\*\s*)?[A-Za-z_]\w*\s*&\s*0x(?:C0|E0|F0|F8)\b/gi;
is( scalar @lead_masks, scalar @body_lead_masks,
    'engine-wide source census finds no pointer or local-byte lead-mask classifier outside the central helper' );
my $range_source = $engine_source;
$range_source =~ s/\bcp\s*<\s*0x80\b//g; # json_put_utf8 encoder branch, not a byte decoder
my @byte_ranges = $range_source =~ /\b[A-Za-z_]\w*\s*(?:>=|>|<=|<)\s*0x(?:80|8F|90|9F|A0|BF|C2|DF|E0|EF|F0|F4)\b/gi;
my @body_byte_ranges = $length_body =~ /\b[A-Za-z_]\w*\s*(?:>=|>|<=|<)\s*0x(?:80|8F|90|9F|A0|BF|C2|DF|E0|EF|F0|F4)\b/gi;
is( scalar @byte_ranges, scalar @body_byte_ranges,
    'engine-wide source census finds no lead or continuation byte-range classifier outside the central helper' );
note( 'The census checks every current C/header file under xlib for utf8_char_len references, common lead-mask forms and byte-range tests; it excludes only the documented JSON encoder scalar threshold. It cannot identify generated code or decoding arithmetic hidden behind macros or helper calls.' );

my $tmux_candidate = ( "\xE2\x9C\x85" . ( 'A' x 240 ) . ' ' . "\xE2\x9C\x85\xF0" );
my $candidate_hex = unpack 'H*', $tmux_candidate;
my $candidate = _run_probe( 'probe', $candidate_hex );
is( $candidate->[1], 244,
    'tmux candidate ending in a truncated four-byte label counts staged code points exactly' );
my $width = _run_probe( 'width', $candidate_hex, 244 );
is_deeply( $width, [ 0, 244 ],
    'the tmux exact-width decision uses the product count and keeps the truncated-label candidate within width' );

SKIP: {
    skip 'Windows compiles the portable helper; the full Ps1Engine renderer probe requires its Unix APIs', 3
        if $^O eq 'MSWin32';
    my $home = File::Spec->catdir( "$WORK", 'home' );
    my $repo = File::Spec->catdir( $home, 'projects', 'issue714-repository' );
    make_path( File::Spec->catdir( $repo, '.git' ) );
    my $config_file = File::Spec->catfile( $repo, '.developer-dashboard.json' );
    my $long_icon = 'A' x 240;
    open my $config_fh, '>:raw', $config_file or die "write $config_file: $!";
    print {$config_fh}
      '{"collectors":['
      . '{"name":"long","command":"true","cwd":"home","interval":60,'
      . '"indicator":{"name":"long","icon":"' . $long_icon . '","priority":1}},'
      . '{"name":"truncated","command":"true","cwd":"home","interval":60,'
      . '"indicator":{"name":"truncated","label":"' . "\xF0" . '","priority":2}}]}'
      or die "write $config_file: $!";
    close $config_fh or die "close $config_file: $!";
    my ( $tmux_output, $tmux_error, $tmux_exit ) = _run_render( $home, $repo );
    is( $tmux_exit, 0, 'the C tmux renderer handles a truncated repository-config label' );
    is( $tmux_error, '', 'the C tmux renderer reports no unexpected error' );
    my $expected_top = "\xF0\x9F\x9A\xA8" . $long_icon . ' ' . "\xF0\x9F\x9A\xA8\xF0";
    is( $tmux_output, $expected_top,
        'the real tmux width-244 path keeps the exactly fitting truncated-label candidate on top' );
}

done_testing();

__END__

=pod

=head1 NAME

t/1252-issue714-utf8-bounds.t - bound UTF-8 sizing in the C prompt engine

=head1 PURPOSE

This ticket-only test compiles the shared UTF-8 bounds header into a temporary probe on every platform. Unix also compiles the full C prompt engine header and judges the tmux renderer path.

It also checks that the native proof workflow accepts the actual Issue 714 pull request source branch, so PR-triggered native evidence cannot silently skip.

=head1 WHY IT EXISTS

Issue 714 found that the C prompt engine trusted a UTF-8 lead byte's nominal width even when the string ended at the NUL terminator or the continuation bytes were invalid. The tmux width path can then read beyond an allocated label. The compact path copies a nominal number of bytes for the first character, so it also needs a focused boundary pin.

=head1 WHEN TO USE

Run this file when changing C UTF-8 sizing, prompt width counting, or compact first-character rendering in xlib/Utf8Bounds.h or xlib/Ps1Engine.h.

=head1 HOW TO USE

Run the ticket-only pin from the repository root with:

  prove -lv t/1252-issue714-utf8-bounds.t

The test asks ExtUtils::CBuilder to compile a temporary C probe against xlib/Utf8Bounds.h. It enumerates every non-NUL lead byte, valid and truncated widths, valid Unicode boundaries, invalid continuations, overlong values, surrogates, and out-of-range scalars. It checks MakeMaker dependencies for the generated XS C and native object, invalid-byte counting, first-character copying at NUL, and the code-point count used by an exact-width tmux candidate. The maintained-source census reads directory entries so checkout paths with spaces work, and it excludes generated HtmlEscape.c so a prior build does not change the census. Unix additionally compiles Ps1Engine.h and checks the exact-width tmux render. Windows skips only that full-engine renderer check because the probe's full-header build requires Unix APIs; the UTF-8 helper tests still run natively. The temporary probe is removed with the test's temporary directory.

=head1 WHAT USES IT

The test uses ExtUtils::CBuilder, the C compiler configured for the current Perl, and the static UTF-8 helpers from xlib/Utf8Bounds.h, which Ps1Engine.h also includes. It does not require AddressSanitizer, so a normal build can judge the deterministic width and copy contracts.

=head1 EXAMPLES

Run just the ticket regression:

  prove -lv t/1252-issue714-utf8-bounds.t

Run the same ticket pin through d2:

  d2 exec prove -lv t/1252-issue714-utf8-bounds.t

=cut
