#!/usr/bin/env perl

use strict;
use warnings;

use File::Spec;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use File::Find qw(find);
use FindBin qw($Bin);
use Test::More tests => 28;

my $repo_root = File::Spec->catdir( $Bin, '..' );
my @source_roots = map { File::Spec->catdir( $repo_root, $_ ) } qw(lib bin);
my @source_files;
for my $root (@source_roots) {
    next if !-d $root;
    find(
        {
            no_chdir => 1,
            wanted   => sub {
                return if !-f $_ || !_is_perl_source( $File::Find::name, $root );
                push @source_files, $File::Find::name;
            },
        },
        $root,
    );
}
push @source_files, File::Spec->catfile( $repo_root, 'app.psgi' )
  if -f File::Spec->catfile( $repo_root, 'app.psgi' );
@source_files = sort @source_files;

my %plain_calls_by_file;
my %plain_references_by_file;
my %thread_calls_by_file;
my @go_api_calls;
for my $source_path (@source_files) {
    open my $source_fh, '<', $source_path
      or die "cannot read product source '$source_path': $!";
    my $source = do { local $/; <$source_fh> };
    close $source_fh or die "cannot close product source '$source_path': $!";
    $source = q{} if !defined $source;
    my $code = $source;
    $code =~ s/^__END__\b.*//ms;
    my @plain_calls = _plain_go_calls($code);
    if ( $source_path =~ m{[/\\]GoRoutine\.pm\z} ) {
        @go_api_calls = @plain_calls;
        next;
    }
    my @plain_references = _plain_go_references($code);
    $plain_calls_by_file{$source_path} = \@plain_calls if @plain_calls;
    $plain_references_by_file{$source_path} = \@plain_references if @plain_references;
    my @thread_calls = _thread_dependency_lines($code);
    $thread_calls_by_file{$source_path} = \@thread_calls if @thread_calls;
}

my @files_with_plain_calls = sort keys %plain_calls_by_file;
my @all_plain_calls = map {
    my $path = $_;
    map { "$path: $_" } @{ $plain_calls_by_file{$path} }
} @files_with_plain_calls;
my @all_plain_references = map {
    my $path = $_;
    map { "$path: $_" } @{ $plain_references_by_file{$path} }
} sort keys %plain_references_by_file;
my @all_thread_calls = map {
    my $path = $_;
    map { "$path: $_" } @{ $thread_calls_by_file{$path} }
} sort keys %thread_calls_by_file;
ok( @source_files, 'the product source census found files to inspect' );
ok( !@all_plain_calls && !@all_plain_references,
    'product sources outside the documented GoRoutine API have no direct plain-go call or coderef' )
  or diag 'plain callback source line(s): ' . join ' | ',
  map { s/^\s+//r } ( @all_plain_calls, @all_plain_references );
ok( !@all_thread_calls,
    'product sources outside GoRoutine have no explicit ithreads dependency' )
  or diag 'ithreads source line(s): ' . join ' | ',
  map { s/^\s+//r } @all_thread_calls;
is( scalar @go_api_calls, 1,
    'GoRoutine retains only one plain go API bridge' );
like( $go_api_calls[0], qr/return go\(sub \{ \$code->\(\@args\) \}\);/,
    'the sole GoRoutine call is the documented named-call bridge' );

my @multiline_calls = _plain_go_calls("go(\n    sub { run_service() },\n);\n");
is( scalar @multiline_calls, 1, 'the census detects a multiline plain go callback' );
my @triggered_calls = _plain_go_calls(
    "Developer::Dashboard::GoRoutine::go(\n"
      . "    sub { step_client() },\n"
      . "    { every => 0.05 },\n"
      . ");\n"
);
is( scalar @triggered_calls, 0,
    'the census allows a triggered callback that runs on the main interpreter' );
my @commented_calls = _plain_go_calls("my \$value = 1; # go sub { stale_example() }\n");
is( scalar @commented_calls, 0, 'the census ignores a plain go callback in an inline comment' );
my @quoted_calls = _plain_go_calls("my \$value = 'go sub { text only }';\n");
is( scalar @quoted_calls, 0, 'the census ignores a plain go callback inside a quoted string' );
my @pod_calls = _plain_go_calls("=head1 EXAMPLE\ngo sub { documentation_only() };\n=cut\n");
is( scalar @pod_calls, 0, 'the census ignores POD beginning with a head directive' );
my @good_calls = _plain_go_calls("good();\n");
is( scalar @good_calls, 0, 'the census does not treat good() as a go call' );
my @goto_calls = _plain_go_calls("goto_x();\n");
is( scalar @goto_calls, 0, 'the census does not treat goto_x() as a go call' );
my @for_calls = _plain_go_calls("=for comment go sub { documentation_only() }\n\n go sub { executable_call() }\n");
is( scalar @for_calls, 1, 'the census resumes after a one-paragraph for directive' );
my @encoding_calls = _plain_go_calls("=encoding UTF-8\ngo sub { executable_call() }\n");
is( scalar @encoding_calls, 1, 'the census resumes after an encoding directive' );
my @begin_calls = _plain_go_calls("=begin comment\ngo sub { documentation_only() }\n=end comment\ngo sub { executable_call() }\n");
is( scalar @begin_calls, 1, 'the census resumes after a matching begin/end block' );
my @thread_fixture = _thread_dependency_lines("# threads->create is comment text\nthreads->create( sub { run_service() } );\n");
is( scalar @thread_fixture, 1, 'the census detects an explicit threads->create call' );
my @thread_string = _thread_dependency_lines("my \$text = 'threads->create';\n");
is( scalar @thread_string, 0, 'the census ignores a thread API name inside a quoted string' );
my @qualified_calls = _plain_go_calls("Developer::Dashboard::GoRoutine::go(sub { run_service() });\n");
is( scalar @qualified_calls, 1, 'the census detects a fully-qualified plain go callback' );
my @coderef_aliases = _plain_go_references("my \$runner = \\&go;\n");
is( scalar @coderef_aliases, 1, 'the census detects a direct go coderef alias' );
my @qualified_coderefs = _plain_go_references("my \$runner = \\&Developer::Dashboard::GoRoutine::go;\n");
is( scalar @qualified_coderefs, 1, 'the census detects a fully-qualified go coderef alias' );
my @typeglob_aliases = _plain_go_references(
    "*runner = *Developer::Dashboard::GoRoutine::go;\nrunner(sub { run_service() });\n"
);
is( scalar @typeglob_aliases, 1,
    'the census flags a copied typeglob go alias for review' );
my @can_dispatch = _plain_go_references(
    "my \$runner = Developer::Dashboard::GoRoutine->can('go');\n\$runner->(sub { run_service() });\n"
);
is( scalar @can_dispatch, 1,
    'the census flags literal can go dispatch for review' );
my @symbolic_dispatch = _plain_go_references(
    "my \$runner = &{ \$dispatch_name }(sub { run_service() });\n"
);
is( scalar @symbolic_dispatch, 1,
    'the census flags symbolic coderef dispatch for review' );
my @value_calls = _plain_go_calls("Developer::Dashboard::GoRoutine::go(\$code);\n");
is( scalar @value_calls, 1, 'the census detects go($code) call shapes' );
my @named_calls = _plain_go_calls("go run_service();\n");
is( scalar @named_calls, 1, 'the census detects a named go callback call' );
my $fixture_root = tempdir( CLEANUP => 1 );
my $fixture_bin = File::Spec->catdir( $fixture_root, 'bin' );
make_path($fixture_bin);
my $extensionless_perl = File::Spec->catfile( $fixture_bin, 'perl-command' );
open my $perl_fixture_fh, '>', $extensionless_perl or die "cannot write Perl fixture: $!";
print {$perl_fixture_fh} "#!/usr/bin/env perl\nprint 'go(\$code)';\n";
close $perl_fixture_fh or die "cannot close Perl fixture: $!";
ok( _is_perl_source( $extensionless_perl, $fixture_bin ),
    'the source census includes an extensionless Perl entrypoint under bin' );
my $extensionless_shell = File::Spec->catfile( $fixture_bin, 'shell-command' );
open my $shell_fixture_fh, '>', $extensionless_shell or die "cannot write shell fixture: $!";
print {$shell_fixture_fh} "#!/bin/sh\n# go sub { not_perl() }\n";
close $shell_fixture_fh or die "cannot close shell fixture: $!";
ok( !_is_perl_source( $extensionless_shell, $fixture_bin ),
    'the source census excludes an extensionless non-Perl entrypoint under bin' );
ok( _is_perl_source( File::Spec->catfile( $fixture_root, 'module.pm' ), $fixture_bin ),
    'the source census continues to include Perl module suffixes outside bin' );

# _is_perl_source($path, $bin_root)
# Classifies Perl modules/scripts and extensionless Perl entrypoints beneath bin.
# Inputs are a source path and bin root; output is true only for Perl source.
sub _is_perl_source {
    my ( $path, $bin_root ) = @_;
    return 1 if $path =~ /\.(?:pm|pl)\z/;
    my $relative = File::Spec->abs2rel( $path, $bin_root );
    my $up = File::Spec->updir;
    return 0 if $relative =~ /\A\Q$up\E(?:[\\\/] | \z)/x;
    open my $entry_fh, '<', $path or die "cannot inspect product entrypoint '$path': $!";
    my $first_line = <$entry_fh> // q{};
    close $entry_fh or die "cannot close product entrypoint '$path': $!";
    return $first_line =~ /\A#!.*\bperl\b/i ? 1 : 0;
}

# _mask_pod($source)
# Replaces POD blocks with whitespace while preserving newlines and line
# numbers. Input is Perl source text; output is text with POD masked.
sub _mask_pod {
    my ($source) = @_;
    my @lines = split /(?<=\n)/, ( $source // q{} ), -1;
    my $in_pod = 0;
    my $in_for_paragraph = 0;
    my $begin_format;
    for my $line (@lines) {
        if ( !$in_pod && !defined $begin_format && $line =~ /^=begin\s+(\S+)/ ) {
            $begin_format = $1;
        }
        elsif ( !$in_pod && !defined $begin_format && $line =~ /^=for\b/ ) {
            $in_for_paragraph = 1;
        }
        elsif ( !$in_pod && !defined $begin_format && $line =~ /^=encoding\b/ ) {
            my $has_newline = $line =~ /\n\z/ ? 1 : 0;
            $line = ( q{ } x ( length($line) - $has_newline ) ) . ( $has_newline ? "\n" : q{} );
            next;
        }
        elsif ( !$in_pod && !defined $begin_format && $line =~ /^=(?:pod|head[1-6]|over|item)\b/ ) {
            $in_pod = 1;
        }
        if ( defined $begin_format ) {
            my $is_end = $line =~ /^=end\s+\Q$begin_format\E\b/ ? 1 : 0;
            my $has_newline = $line =~ /\n\z/ ? 1 : 0;
            $line = ( q{ } x ( length($line) - $has_newline ) ) . ( $has_newline ? "\n" : q{} );
            undef $begin_format if $is_end;
            next;
        }
        if ( !$in_pod && $in_for_paragraph ) {
            if ( $line =~ /^\s*\z/ ) {
                $in_for_paragraph = 0;
                next;
            }
            my $has_newline = $line =~ /\n\z/ ? 1 : 0;
            $line = ( q{ } x ( length($line) - $has_newline ) ) . ( $has_newline ? "\n" : q{} );
            next;
        }
        next if !$in_pod;
        my $is_cut = $line =~ /^=cut\b/ ? 1 : 0;
        my $has_newline = $line =~ /\n\z/ ? 1 : 0;
        $line = ( q{ } x ( length($line) - $has_newline ) ) . ( $has_newline ? "\n" : q{} );
        $in_pod = 0 if $is_cut;
    }
    return join q{}, @lines;
}

# _plain_go_calls($source)
# Masks non-code text, then returns direct bare or fully-qualified
# go(sub) callbacks and go($code) invocations as line-labelled source. Input is Perl source text;
# output is a list of matching source lines.
sub _plain_go_calls {
    my ($source) = @_;
    my $masked = _mask_source($source);
    my @lines = split /\n/, ( $source // q{} ), -1;
    my @calls;
    while ( $masked =~ /(?<![\w])(?:[A-Za-z_]\w*(?:::\w+)*::)?go\s*(?:\(\s*(?:sub\b|\$[A-Za-z_]\w*|[A-Za-z_]\w*(?:::\w+)*)|\s+sub\b|\s+[A-Za-z_]\w*(?:::\w+)*\s*\()/g ) {
        my $line_number = 1 + ( substr( $masked, 0, $-[0] ) =~ tr/\n/\n/ );
        my $line = $lines[ $line_number - 1 ] // q{};
        next if _go_has_trigger_options( $masked, $-[0] );
        push @calls, "line $line_number: $line";
    }
    return @calls;
}

# _go_has_trigger_options($masked_source, $call_start)
# Identifies a parenthesised go invocation with a hash reference containing a
# main-interpreter trigger option. Inputs are masked Perl source and the byte
# offset of the matched call; output is true only for a top-level second
# argument that selects after, every, readable, writable or pid dispatch.
sub _go_has_trigger_options {
    my ( $masked_source, $call_start ) = @_;
    my $open = index( $masked_source, '(', $call_start );
    return 0 if $open < 0;
    my ( $paren_depth, $brace_depth, $bracket_depth ) = ( 1, 0, 0 );
    my $second_argument_start;
    my $close;
    for ( my $index = $open + 1; $index < length $masked_source; $index++ ) {
        my $character = substr( $masked_source, $index, 1 );
        if ( $character eq '(' ) {
            $paren_depth++;
        }
        elsif ( $character eq ')' ) {
            $paren_depth--;
            if ( !$paren_depth ) {
                $close = $index;
                last;
            }
        }
        elsif ( $character eq '{' ) {
            $brace_depth++;
        }
        elsif ( $character eq '}' ) {
            $brace_depth-- if $brace_depth;
        }
        elsif ( $character eq '[' ) {
            $bracket_depth++;
        }
        elsif ( $character eq ']' ) {
            $bracket_depth-- if $bracket_depth;
        }
        elsif ( $character eq ','
            && $paren_depth == 1
            && !$brace_depth
            && !$bracket_depth )
        {
            $second_argument_start = $index + 1 if !defined $second_argument_start;
        }
    }
    return 0 if !defined $close || !defined $second_argument_start;
    my $second_argument = substr(
        $masked_source,
        $second_argument_start,
        $close - $second_argument_start,
    );
    return $second_argument =~ /\A\s*\{(?:(?!\}).)*\b(?:after|every|readable|writable|pid)\s*=>/s
      ? 1
      : 0;
}

# _plain_go_references($source)
# Finds direct references and indirect dispatch forms that could invoke the
# plain go function. Input is Perl source text; output is line-labelled source
# for manual review where typeglob or symbolic name resolution is required.
sub _plain_go_references {
    my ($source) = @_;
    my $masked = _mask_source($source);
    my @lines = split /\n/, ( $source // q{} ), -1;
    my @references;
    my %reported_lines;
    while ( $masked =~ /\\\s*&\s*(?:[A-Za-z_]\w*(?:::\w+)*::)?go\b/g ) {
        my $line_number = 1 + ( substr( $masked, 0, $-[0] ) =~ tr/\n/\n/ );
        push @references, 'line ' . $line_number . ': ' . ( $lines[ $line_number - 1 ] // q{} );
        $reported_lines{$line_number} = 1;
    }
    while ( $masked =~ /\*\s*[A-Za-z_]\w*\s*=\s*\*(?:[A-Za-z_]\w*(?:::\w+)*::)?go\b/g ) {
        my $line_number = 1 + ( substr( $masked, 0, $-[0] ) =~ tr/\n/\n/ );
        if ( !$reported_lines{$line_number}++ ) {
            push @references, 'line ' . $line_number . ': ' . ( $lines[ $line_number - 1 ] // q{} );
        }
    }
    while ( $masked =~ /(?:->\s*)?\bcan\s*\(/g ) {
        my $offset = $-[0];
        my $candidate = substr( $source // q{}, $offset );
        next if $candidate !~ /\A(?:->\s*)?\bcan\s*\(\s*(['"])go\1\s*\)/;
        my $line_number = 1 + ( substr( $masked, 0, $offset ) =~ tr/\n/\n/ );
        if ( !$reported_lines{$line_number}++ ) {
            push @references, 'line ' . $line_number . ': ' . ( $lines[ $line_number - 1 ] // q{} );
        }
    }
    while ( $masked =~ /&\s*\{[^}]+\}\s*\(/g ) {
        my $line_number = 1 + ( substr( $masked, 0, $-[0] ) =~ tr/\n/\n/ );
        if ( !$reported_lines{$line_number}++ ) {
            push @references, 'line ' . $line_number . ': ' . ( $lines[ $line_number - 1 ] // q{} );
        }
    }
    return @references;
}

# _thread_dependency_lines($source)
# Finds direct source references that require Perl interpreter threads.
# Input is Perl source text; output is matching line-labelled source.
sub _thread_dependency_lines {
    my ($source) = @_;
    my $masked = _mask_source($source);
    my @source_lines = split /\n/, ( $source // q{} ), -1;
    my @masked_lines = split /\n/, $masked, -1;
    my @matches;
    for my $index ( 0 .. $#masked_lines ) {
        next if $masked_lines[$index] !~ /\b(?:threads::shared|use\s+threads\b|require\s+threads\b|Thread->new|threads->create|useithreads)\b/;
        push @matches, 'line ' . ( $index + 1 ) . ': ' . ( $source_lines[$index] // q{} );
    }
    return @matches;
}

# _mask_source($source)
# Masks POD, comments, and ordinary quoted strings without moving newlines.
# Input is Perl source text; output is same-length text with non-code masked.
sub _mask_source {
    my ($source) = @_;
    $source = _mask_pod($source);
    my $masked = q{};
    my $quote;
    my $escaped = 0;
    my @characters = split //, ( $source // q{} );
    for ( my $index = 0; $index < @characters; $index++ ) {
        my $character = $characters[$index];
        if ( defined $quote ) {
            $masked .= $character eq "\n" ? "\n" : q{ };
            if ($escaped) {
                $escaped = 0;
                next;
            }
            if ( $character eq q{\\} ) {
                $escaped = 1;
                next;
            }
            undef $quote if $character eq $quote;
            next;
        }
        if ( $character eq q{'} || $character eq q{"} ) {
            $quote = $character;
            $masked .= q{ };
            next;
        }
        if ( $character eq q{#} ) {
            while ( $index < @characters && $characters[$index] ne "\n" ) {
                $masked .= q{ };
                $index++;
            }
            if ( $index < @characters ) {
                $masked .= "\n";
            }
            next;
        }
        $masked .= $character;
    }
    return $masked;
}

__END__

=head1 NAME

t/1246-issue595-websocket-plain-go.t - census product sources for plain go callbacks

=head1 PURPOSE

This Issue 595 source pin scans product Perl sources under C<lib/> and C<bin/>, plus C<app.psgi>, for direct plain C<go(sub { ... })> calls, named C<go some_function(...)> calls, explicit Perl ithreads APIs, and unresolved dispatch forms that could reach C<go>. It masks POD, comments, and ordinary quoted strings before judging executable source. C<go> calls with a top-level trigger option such as C<every> are main-interpreter routines and are allowed. The documented C<GoRoutine> API bridge is checked as a separately named survivor.

=head1 WHY IT EXISTS

The known WebSocket callback requires Perl interpreter threads and leaves realtime unavailable on threadless Perl. Moving that loop to a companion process must remove this direct plain call while preserving triggered routines that the main interpreter pumps.

=head1 WHEN TO USE

Run this test while changing the WebSocket launcher or replacing the current serving routine entry point.

=head1 HOW TO USE

  d2 exec prove -blv t/1246-issue595-websocket-plain-go.t

Every C<.pm> and C<.pl> file beneath the product source roots is inspected. A plain match outside C<GoRoutine.pm> is a deliberate red until the companion launcher replaces the callback. Trigger options C<after>, C<every>, C<readable>, C<writable>, and C<pid> are classified separately because they use the main-interpreter dispatcher. C<GoRoutine.pm> is checked for its single documented API bridge, which preserves the general plain C<go> API and may require ithreads.

=head1 WHAT USES IT

The Issue 595 pin-first workflow uses this test to prove that no product source directly starts a plain C<go(sub { ... })> callback.

=head1 EXAMPLES

Run this source pin on its own:

  d2 exec prove -blv t/1246-issue595-websocket-plain-go.t

=head1 LIMITS

This detects bare and fully-qualified direct calls, named calls, explicit coderef references, and simple aliases. It does not resolve typeglob aliases, dynamically constructed calls, C<can()> lookups, or arbitrary indirect variable invocation. Explicit thread API references are checked outside C<GoRoutine.pm>, whose engine supports the public plain C<go> API. The pin does not prove a threadless end-to-end WebSocket subscribe/delta/command round trip, which remains a separate runtime and platform proof.

The scanner stops at C<__END__>, masks POD blocks beginning at C<=pod>, C<=head1> through C<=head6>, C<=over>, or C<=item> through C<=cut>, masks C<=begin FORMAT> through the matching C<=end FORMAT>, one-paragraph C<=for>, and one-line C<=encoding> directives, and masks ordinary single- and double-quoted strings and Perl comments. Focused fixtures pin multiline, fully-qualified, and named calls, bare and fully-qualified coderef references, copied typeglob aliases, literal C<can('go')> lookups, symbolic C<&{...}> dispatch, inline comments, quoted strings, and each POD scope. The census reports indirect forms as unresolved review items because it does not resolve names or prove the runtime target. It is not a complete Perl parser; quote operators, regex literals, heredoc bodies, and arbitrary dynamic call construction remain outside its lexical model.

=cut
