use strict;
use warnings;

# Issue 555 AC22 (R9): 100 percent documentation is held by a test,
# not by memory.
#
# The 17 Dec 2026 counted audit found documentation partial and in
# places false, with no test holding any of the numbers, so 100
# percent would have been a day, not a gate. This file enumerates
# the public surface FROM THE CODE, never from the documentation,
# and fails by name when a unit lands undocumented:
#
#   1. Public subs. Every lib/**/*.pm, named sub declarations owned
#      by the package standing at that point, indented declarations
#      and declarations sharing a line with a package statement or
#      another statement, or split across lines, included (a named
#      sub is a package sub however it is laid out), comment text
#      and heredoc bodies skipped
#      (PageRuntime generates Perl programs whose subs are not its
#      own), documented by name in that module's own POD (a heading
#      or item, C<...>, a method, fully qualified or plain call, or
#      leading a verbatim line). Every module must also carry NAME,
#      SYNOPSIS and DESCRIPTION. Underscore subs are private by the
#      product's own convention and lifecycle boilerplate is not a
#      caller face; both are named below, and import IS in.
#   2. CLI commands and aliases. InternalCLI helper_names and
#      helper_aliases plus the bin/d2 switchboard words help and
#      version, each command named as "d2 <command>" in the Help
#      catalogue and in the bin/d2 POD. The catalogue carries the
#      aliases by delegating to helper_aliases, so no literal stands
#      there to check; each alias is named in the bin/d2 POD.
#   3. CLI actions. Dispatch literals: $action/$sub comparisons
#      under each $cmd section of share/private-cli/_dashboard-core,
#      and the lib dispatchers for api, file, path and skills, each
#      named as "<command> <action>" in the Help catalogue or the
#      bin/d2 POD. Internal foreground commands and skills _exec
#      are excluded by name below.
#   4. CLI options. Every GetOptionsFromArray specification, and
#      every specification passed through the CLI::Paths wrapper
#      _get_options_from_array, in lib
#      and in the public _dashboard-core sections (a "!" boolean
#      also owes its --no- spelling), the manual option literals in
#      bin/d2, CLI::Ticket and CLI::Upgrade, and the ps1 option
#      table in xlib/Ps1Engine.h. Delegated argument sets (grep, rg,
#      Docker Compose) belong to those tools and are not enumerated.
#   5. Configuration keys. Every literal hash key in a subscript
#      chain read off the configuration carrying variables named
#      below, quoted or bare at any depth, in lib and
#      _dashboard-core.
#      This is the one face Perl cannot enumerate exactly: a key
#      read through a differently named variable, or only written,
#      is outside it, and the header says so rather than pretending.
#      Computed and state fields that share those variables are
#      excluded per file and key, with reasons.
#   6. Environment variables. $ENV{...}, $env:... and shell
#      DD_/DEVELOPER_DASHBOARD_ reads over lib, bin, share, script,
#      app.psgi and the installers. Internal markers, test seams
#      and CI variables are excluded by name with reasons, never
#      silently.
#
# Documented, for faces 4 to 6, means named in the documentation
# corpus: docs/wiki templates, guide POD, module POD, bin/d2 POD,
# README and the Help catalogue. That is named, not a quality
# grade; truth is the hostile read's job. What this gate promises
# is narrower and mechanical: nothing new lands unnamed.
#
# Every exclusion must still be enumerated. A stale exclusion fails
# here too, so the lists below cannot rot into a silent allowlist.
# Denominators have floors, so an enumeration that quietly breaks
# and finds nothing fails instead of passing empty.
#
# Positional slots, special forms, routes, pictures and prose truth
# are not mechanically enumerable this way and are not claimed.
# docs/, share/ and xlib/ do not all ship in the distribution, so a
# tarball run skips cleanly, as t/1166 does.

use FindBin qw($Bin);
use File::Find qw(find);
use File::Spec;
use Test::More;

my $repo = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );

plan skip_all => 'docs/wiki, share/private-cli and xlib do not all ship in the distribution'
  if !-d File::Spec->catdir( $repo, 'docs', 'wiki' )
  || !-f File::Spec->catfile( $repo, 'share', 'private-cli', '_dashboard-core' )
  || !-f File::Spec->catfile( $repo, 'xlib', 'Ps1Engine.h' );

sub _path { return File::Spec->catfile( $repo, split m{/}, $_[0] ) }

sub _slurp {
    my ($path) = @_;
    open my $fh, '<:encoding(UTF-8)', $path or die "read $path: $!";
    my $text = do { local $/; <$fh> };
    close $fh;
    return defined $text ? $text : '';
}

# File::Find joins descendant names with a forward slash even on
# Windows, where the top directory it was handed carries backslashes,
# so a discovered name can read C:\repo\lib/Developer/Dashboard.pm.
# _path builds native names only, so an unnormalised discovered name
# never matches a _path lookup in %module_parts and that module drops
# out of the inventory. canonpath puts every separator in the native
# form; the spec class is an argument so the Windows shape can be
# probed below on any platform.
sub _canonical_path {
    my ( $path, $spec ) = @_;
    return ( $spec // 'File::Spec' )->canonpath($path);
}

sub _files_under {
    my ( $dir, $pattern ) = @_;
    my @files;
    find(
        {   no_chdir => 1,
            wanted   => sub {
                push @files, _canonical_path($File::Find::name)
                  if -f $_ && $_ =~ $pattern;
            },
        },
        File::Spec->catdir( $repo, split m{/}, $dir ),
    );
    return sort @files;
}

sub _relative {
    my ($path) = @_;
    $path =~ s{\A\Q$repo\E[\\/]}{};
    $path =~ s{\\}{/}g;
    return $path;
}

# One delimited span starting at $index, which stands on the opening
# delimiter: the index just past its close, or the end of the line if
# it does not close there. Paired delimiters nest; a backslash steps
# over the next character.
sub _span_end {
    my ( $text, $index ) = @_;
    my %paired = ( '{' => '}', '(' => ')', '[' => ']', '<' => '>' );
    my $open   = substr $text, $index, 1;
    my $close  = $paired{$open} // $open;
    my $depth  = 1;
    $index++;
    while ( $index < length $text ) {
        my $char = substr $text, $index, 1;
        $index++;
        if ( $char eq '\\' ) { $index++; next }
        if ( $close ne $open && $char eq $open ) { $depth++; next }
        if ( $char eq $close ) {
            $depth--;
            return $index if $depth <= 0;
        }
    }
    return $index;
}

# Perl code with its comments removed, line by line so a shape this
# scanner misreads can cost one line and never the file. A hash
# outside a token is a comment in Perl, the $# last-index sigil
# aside, so the tokens that can carry a hash are stepped over whole:
# quoted strings, the q family, m, s, tr and y with the delimiters
# this codebase uses, and a bare slash pattern where a term can
# stand (after =~, an opening bracket, an operator or a keyword
# such as split, never after a term, where a slash is division).
# Their text stays in the output; only the comment goes. Without
# this, "# example; sub phantom { 1 }" enumerated a public sub Perl
# never defines, and a trailing comment did the same. A hash inside
# a token shape not named here truncates its own line, which is the
# stated limit of a scanner that is not a Perl parser.
sub _code_without_comments {
    my ($text) = @_;
    my @lines;
    for my $line ( split /\n/, $text, -1 ) {
        my ( $out, $index ) = ( '', 0 );
        while ( $index < length $line ) {
            my $rest = substr $line, $index;
            my $char = substr $line, $index, 1;
            my $before = substr $line, 0, $index;
            if ( $char eq '#' && $before !~ /\$\z/ ) { last }
            if ( $char eq q{'} || $char eq q{"} || $char eq q{`} ) {
                my $end = _span_end( $line, $index );
                $out .= substr $line, $index, $end - $index;
                $index = $end;
                next;
            }
            if (   $before !~ /[\w\$\@%*]\z/
                && $before !~ /(?:->|::)\z/
                && $rest =~ /\A(qq|qw|qr|qx|q|m|s|tr|y)([\{\(\[<\/!#|])/ )
            {
                my ( $operator, $delimiter ) = ( $1, $2 );
                my $end = _span_end( $line, $index + length $operator );
                if ( $operator =~ /\A(?:s|tr|y)\z/ && $end < length $line ) {
                    if ( $delimiter =~ /[\{\(\[<]/ ) {
                        $end++ while $end < length $line && substr( $line, $end, 1 ) =~ /\s/;
                        $end = _span_end( $line, $end ) if $end < length $line;
                    }
                    else {
                        while ( $end < length $line ) {
                            my $inside = substr $line, $end, 1;
                            $end++;
                            last if $inside eq $delimiter;
                            $end++ if $inside eq '\\';
                        }
                    }
                }
                $out .= substr $line, $index, $end - $index;
                $index = $end;
                next;
            }
            if ( $char eq '/' ) {
                my $significant = $before;
                $significant =~ s/\s+\z//;
                if (   $significant eq ''
                    || $significant =~ /[=~\(\,\[\{;!&|?:+\-*%<>^]\z/
                    || $significant =~ /\b(?:return|if|unless|while|until|split|grep|and|or|not|print|say|die|warn)\z/ )
                {
                    my $end = _span_end( $line, $index );
                    $out .= substr $line, $index, $end - $index;
                    $index = $end;
                    next;
                }
            }
            $out .= $char;
            $index++;
        }
        push @lines, $out;
    }
    return join "\n", @lines;
}

# The heredoc tags one code line opens. A quoted tag may be spaced
# from the arrows; an unquoted tag stands against them in Perl and
# may be any case, <<eof as much as <<PERL. Case alone cannot be
# widened, though: $value<<shift_count is a shift, and reading it
# as a heredoc would swallow every declaration until a line that
# never comes. So an unquoted tag counts only where a term can
# stand, never straight after a term (a variable, a number, a
# closing bracket or quote, a ++ or --). A bareword before the
# arrows is a keyword or a call taking the heredoc, as in
# "return <<eof" and "sprintf <<eof". Comment text is already out
# of the line, so a C<< ... >> in a comment opens nothing.
sub _heredoc_tags {
    my ($line) = @_;
    my @tags;
    while ( $line =~ /<<~?/g ) {
        my $start = $-[0];
        my $rest  = substr $line, pos $line;
        if ( $rest =~ /\A\s*(?:'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)")/ ) {
            push @tags, $1 // $2;
            next;
        }
        next if $rest !~ /\A([A-Za-z_]\w*)/;
        my $tag    = $1;
        my $before = substr $line, 0, $start;
        $before =~ s/\s+\z//;
        next
          if $before =~ /(?:\$\#?[\w:]+|[\@%][\w:]*|\d|[\)\]\}'"`]|\+\+|--)\z/;
        push @tags, $tag;
    }
    return @tags;
}

# Split one Perl source into code and POD. With skip_heredocs, heredoc
# bodies leave the code too: generated-script text is not the module's
# own declarations. The environment face keeps them, because a
# generated runner really does read those variables.
sub _split_pod {
    my ( $text, $skip_heredocs ) = @_;
    my ( @code, @pod, @heredoc );
    my ( $in_pod, $ended ) = ( 0, 0 );
    for my $line ( split /\n/, $text ) {
        if ( $skip_heredocs && @heredoc && !$ended ) {
            my $stripped = $line;
            $stripped =~ s/\A\s+|\s+\z//g;
            shift @heredoc if $stripped eq $heredoc[0];
            next;
        }
        if ( !$ended && $line =~ /\A__(?:END|DATA)__\s*\z/ ) { $ended = 1; next }
        if ($ended) { push @pod, $line; next }
        # A line opening =word is POD in Perl itself, not a guess;
        # =cut closes the block and is itself code, so the state is
        # settled before the line is filed, in one step.
        $in_pod = $line =~ /\A=cut\b/ ? 0 : 1 if $line =~ /\A=[a-zA-Z]/;
        push @{ $in_pod ? \@pod : \@code }, $line;
        if ( $skip_heredocs && !$in_pod && $line =~ /<</ ) {
            push @heredoc, _heredoc_tags( _code_without_comments($line) );
        }
    }
    return ( join( "\n", @code ), join( "\n", @pod ) );
}

my @modules = _files_under( 'lib', qr/\.pm\z/ );
my %module_parts;
for my $path (@modules) {
    my ( $code, $pod ) = _split_pod( _slurp($path), 1 );
    $module_parts{$path} = { code => $code, pod => $pod };
}
my ( $bin_code, $bin_pod ) = _split_pod( _slurp( _path('bin/d2') ), 1 );
my $help = _slurp( _path('lib/Developer/Dashboard/CLI/Help.pm') );
my $core = _slurp( _path('share/private-cli/_dashboard-core') );

my $corpus = join "\n",
  ( map { _slurp($_) } _files_under( 'docs/wiki', qr/\.md\z/ ) ),
  ( map { _slurp($_) } _files_under( 'lib', qr/\.pod\z/ ) ),
  ( map { $module_parts{$_}{pod} } @modules ),
  $bin_pod, _slurp( _path('README.md') ), $help;

my %corpus_words   = map { $_ => 1 } $corpus =~ /([A-Za-z_][A-Za-z0-9_]*)/g;
my %corpus_options = map { $_ => 1 }
  $corpus =~ /(?<![A-Za-z0-9_-])(--[a-z][a-z0-9-]*|-[A-Za-z])(?![A-Za-z0-9_-])/g;

sub _judge {
    my ( $face, $units, $missing, $floor ) = @_;
    cmp_ok( $units, '>=', $floor, "$face: enumeration still finds its surface ($units units)" );
    is_deeply( $missing, [], "$face: every enumerated unit is documented" )
      or diag "$face undocumented (" . scalar(@$missing) . " of $units):\n  "
      . join( "\n  ", @$missing );
    return;
}

# ---- 1. Public subs and module POD shape ---------------------------

my %boilerplate = map { $_ => 1 }
  qw(DESTROY BUILD BUILDARGS DEMOLISH AUTOLOAD BEGIN END INIT CHECK UNITCHECK CLONE
  STORABLE_freeze STORABLE_thaw);

sub _sub_documented {
    my ( $name, $pod ) = @_;
    my $n = quotemeta $name;
    return 1 if $pod =~ /^=(?:head[1-4]|item)\b[^\n]*\b$n\b/m;
    return 1 if $pod =~ /[CBLFI]<[^>\n]*\b$n\b[^>\n]*>/;
    return 1 if $pod =~ /(?:->|::)$n\b/;
    return 1 if $pod =~ /\b$n\s*\(/;
    return 1 if $pod =~ /^\s+$n\b/m;
    return 0;
}

# Public named subs in one module's code, each as [ package, name ],
# in declaration order. Layout does not make a named sub private, so
# a declaration is taken wherever a statement can start: at the start
# of a line, indented or not, or after a semicolon or a brace on the
# same line, and the whitespace between the keyword and the name may
# carry newlines and a comment, because Perl allows both and a
# line-by-line scan let "sub" on one line and its name on the next
# past the denominator and the missing list alike. Comment text is
# removed first (see _code_without_comments), so a declaration
# shaped example in a comment defines no unit. A scan that stopped at the
# package statement would let "package Probe; sub new_probe { ... }"
# past the floor and the missing list alike, and the same went for a
# second sub after a closing brace. A fully qualified declaration
# belongs to the package it names, not the one standing. POD and
# heredoc bodies are already out of $code (see _split_pod); a
# declaration-shaped fragment inside some other string would still be
# counted, which fails loudly here rather than passing silently.
# Package block scope is not tracked: after "package Probe { ... }"
# closes, a later declaration with no package statement of its own is
# filed under Probe, so it still owes documentation in this module,
# under the wrong owner rather than not at all.
sub _public_subs {
    my ($code) = @_;
    $code = _code_without_comments($code);
    my ( @subs, %seen );
    my $package = '?';
    while (
        $code =~ /(?:\A|^|[;{}])\s*
                  (?:package\s+([A-Za-z_]\w*(?:::[A-Za-z_]\w*)*)
                    |sub\s+([A-Za-z_]\w*(?:::[A-Za-z_]\w*)*))/gxm
      )
    {
        if ( defined $1 ) { $package = $1; next }
        my ( $owner, $name ) = $2 =~ /\A(?:(.+)::)?([A-Za-z_]\w*)\z/;
        $owner //= $package;
        next if $name =~ /\A_/ || $boilerplate{$name} || $seen{"$owner\0$name"}++;
        push @subs, [ $owner, $name ];
    }
    return @subs;
}

# Probes of the gate itself, so a selector that quietly stops seeing
# a shape fails here instead of passing a smaller surface.
{
    require File::Spec::Win32;
    is( _canonical_path( q{C:\repo\lib/Developer/Dashboard.pm}, 'File::Spec::Win32' ),
        File::Spec::Win32->catfile( q{C:\repo}, qw(lib Developer Dashboard.pm) ),
        'gate probe: a Windows mixed-separator discovered path matches the _path shape' );

    my $fixture = join "\n",
      'package Probe::Outer;',
      'sub plain { return 1 }',
      '    sub indented { return 1 }',
      '  package Probe::Inner;',
      '      sub inner_indented { return 1 }',
      '    sub _private { return 1 }',
      '    sub DESTROY { return 1 }',
      q{my $generated = <<'PERL';},
      '    sub in_heredoc { return 1 }',
      'PERL',
      '=head1 NAME',
      '    sub in_pod { return 1 }',
      '=cut',
      '    sub after_cut { return 1 }',
      'package Probe::SameLine; sub same_line { return 1 } sub after_close { return 1 }',
      'use strict; sub after_statement { return 1 }',
      'sub Probe::Elsewhere::qualified { return 1 }',
      'my $anonymous = sub { return 1 };',
      '# sub in_comment { return 1 }',
      'package Probe::Versioned 1.2; sub versioned { return 1 }',
      '# example; sub phantom_comment { return 1 }',
      'my $trailing = 1; # note; sub phantom_trailing { return 1 }',
      q{my $hash = "# not a comment"; sub after_quoted_hash { return 1 }},
      q{my $single = '#'; sub after_single_hash { return 1 }},
      'my $last = $#items; sub after_last_index { return 1 }',
      q{my $matched = $line =~ /\A[;#]/; sub after_regex_hash { return 1 }},
      'sub',
      '    split_line { return 1 }',
      'sub # the name follows on the next line',
      '    after_comment_name { return 1 }',
      'package',
      '    Probe::SplitPackage;',
      'sub split_package_sub { return 1 }',
      'my $lower = <<eof;',
      '    sub in_lowercase_heredoc { return 1 }',
      'eof',
      'my $squiggly = <<~sql;',
      '      sub in_indented_heredoc { return 1 }',
      '    sql',
      'my $mask = $value<<shift_probe;',
      'sub after_shift { return 1 }',
      '';
    my ($code) = _split_pod( $fixture, 1 );
    is_deeply(
        [ map { join '::', @$_ } _public_subs($code) ],
        [   'Probe::Outer::plain',           'Probe::Outer::indented',
            'Probe::Inner::inner_indented',  'Probe::Inner::after_cut',
            'Probe::SameLine::same_line',    'Probe::SameLine::after_close',
            'Probe::SameLine::after_statement',
            'Probe::Elsewhere::qualified',   'Probe::Versioned::versioned',
            'Probe::Versioned::after_quoted_hash',
            'Probe::Versioned::after_single_hash',
            'Probe::Versioned::after_last_index',
            'Probe::Versioned::after_regex_hash',
            'Probe::Versioned::split_line',
            'Probe::Versioned::after_comment_name',
            'Probe::SplitPackage::split_package_sub',
            'Probe::SplitPackage::after_shift',
        ],
        'gate probe: indented, same-line and line-split declarations are '
          . 'caught, a quoted, regex or last-index hash hides none of them, '
          . 'and POD, heredoc in any case, private, boilerplate, anonymous '
          . 'and comment ones are not units, nor is a shift a heredoc'
    );
}

{
    my ( @missing, @shape );
    my $units = 0;
    for my $path (@modules) {
        my ( $code, $pod ) = @{ $module_parts{$path} }{qw(code pod)};
        my $relative = _relative($path);
        for my $head (qw(NAME SYNOPSIS DESCRIPTION)) {
            push @shape, "$relative has no =head1 $head" if $pod !~ /^=head1 \Q$head\E\s*$/m;
        }
        for my $sub ( _public_subs($code) ) {
            my ( $package, $name ) = @$sub;
            $units++;
            push @missing, "${package}::$name ($relative)"
              if !_sub_documented( $name, $pod );
        }
    }
    is_deeply( \@shape, [], 'modules: every module carries NAME, SYNOPSIS and DESCRIPTION' )
      or diag join "\n  ", '', @shape;
    _judge( 'public subs', $units, [ sort @missing ], 600 );
}

# ---- 2. CLI commands and aliases -----------------------------------

my $internal_cli = $module_parts{ _path('lib/Developer/Dashboard/InternalCLI.pm') }{code};
my ($helper_list) = $internal_cli =~ /sub helper_names \{\s*return qw\((.*?)\)/s;
my @helpers = split ' ', $helper_list // '';
my ($alias_block) = $internal_cli =~ /sub helper_aliases \{(.*?)\n\}/s;
my %aliases = ( $alias_block // '' ) =~ /(\w[\w-]*)\s*=>\s*'([\w-]+)'/g;

{
    my @missing;
    for my $command ( @helpers, qw(help version) ) {
        push @missing, "d2 $command is not in the Help catalogue"
          if $help !~ /\bd2 \Q$command\E\b/;
        push @missing, "d2 $command is not in the bin/d2 POD"
          if $bin_pod !~ /\bd2 \Q$command\E\b/;
    }
    for my $alias ( sort keys %aliases ) {
        push @missing, "alias $alias is not in the bin/d2 POD" if $bin_pod !~ /\b\Q$alias\E\b/;
    }
    _judge( 'CLI commands and aliases',
        scalar(@helpers) + 2 + scalar( keys %aliases ), \@missing, 45 );
}

# Internal dispatch names, excluded from the action and option faces:
# foreground service entries the switchboard never offers a user.
my %internal_commands = map { $_ => 1 } qw(
  web-foreground system-menu-foreground web-ssl-backend-foreground
  collector-loop-foreground collector-worker-foreground
  collector-supervisor-foreground
);

# Split _dashboard-core into its $cmd sections, in order.
my @core_sections;
{
    my $current = '';
    my %by_command;
    for my $line ( split /\n/, $core ) {
        if ( $line =~ /^\s*(?:elsif|if)\s*\(\s*\$cmd eq '([\w-]+)'/ ) {
            $current = $1;
            push @core_sections, $by_command{$current} //= { command => $current, lines => [] }
              if !grep { $_->{command} eq $current } @core_sections;
        }
        push @{ $by_command{$current}{lines} }, $line if $current ne '';
    }
    $_->{text} = join "\n", @{ $_->{lines} } for @core_sections;
}

# The internal list filters the action and option faces, so it is an
# exclusion list like every other one here: each name must still be
# a dispatch section, or a removed internal command would leave a
# stale exclusion standing and the list would rot into an allowlist.
{
    my %sections = map { $_->{command} => 1 } @core_sections;
    my @stale = grep { !$sections{$_} } sort keys %internal_commands;
    is_deeply( \@stale, [], 'internal commands: no stale exclusion' ) or diag "@stale";
}

# ---- 3. CLI actions -------------------------------------------------

{
    my %actions;
    for my $section (@core_sections) {
        next if $internal_commands{ $section->{command} };
        $actions{"$section->{command} $_"} = 1
          for $section->{text} =~ /\$(?:action|sub) eq '([\w-]+)'/g;
    }
    my %dispatchers = (
        'lib/Developer/Dashboard/CLI/API.pm'    => 'api',
        'lib/Developer/Dashboard/CLI/Files.pm'  => 'file',
        'lib/Developer/Dashboard/CLI/Paths.pm'  => 'path',
        'lib/Developer/Dashboard/CLI/Skills.pm' => 'skills',
    );
    for my $file ( sort keys %dispatchers ) {
        $actions{"$dispatchers{$file} $_"} = 1
          for $module_parts{ _path($file) }{code} =~ /\$action eq '([\w-]+)'/g;
    }
    # skills _exec is the skill command runner seam, never typed by a
    # user; docker help and -h are the universal help words.
    my %excluded = map { $_ => 1 } ( 'skills _exec', 'docker help', 'docker -h' );
    my @stale = grep { !$actions{$_} } sort keys %excluded;
    is_deeply( \@stale, [], 'CLI actions: no stale exclusion' ) or diag "@stale";
    my @units = grep { !$excluded{$_} } sort keys %actions;
    my @missing = grep { $help !~ /\b\Q$_\E\b/ && $bin_pod !~ /\b\Q$_\E\b/ } @units;
    _judge( 'CLI actions', scalar @units, \@missing, 50 );
}

# ---- 4. CLI options -------------------------------------------------

# Every option specification block in one source, parentheses
# balanced with quoted strings stepped over. CLI::Paths does not
# call GetOptionsFromArray at its call sites: it passes its
# specifications to _get_options_from_array, which forwards them,
# so a scan for the direct name alone saw only the forwarding call
# and a Paths-only option would have left the inventory unchanged.
# Both names are taken, and comment text is removed first so a
# call shaped example in a comment specifies nothing.
sub _getopt_blocks {
    my ($text) = @_;
    $text = _code_without_comments($text);
    my @blocks;
    while ( $text =~ /(?:GetOptionsFromArray|_get_options_from_array)\s*\(/g ) {
        my $start = pos($text);
        my ( $depth, $index ) = ( 1, $start );
        while ( $index < length $text && $depth > 0 ) {
            my $char = substr $text, $index, 1;
            if ( $char eq q{'} || $char eq q{"} ) {
                $index++;
                while ( $index < length $text ) {
                    my $inside = substr $text, $index, 1;
                    $index++;
                    last if $inside eq $char;
                    $index++ if $inside eq '\\';
                }
                next;
            }
            $depth++ if $char eq '(';
            $depth-- if $char eq ')';
            $index++;
        }
        push @blocks, substr $text, $start, $index - $start;
        pos($text) = $index;
    }
    return @blocks;
}

# The option names one source specifies, a "!" boolean owing its
# --no- spelling too.
sub _option_names_in {
    my ($source) = @_;
    my %options;
    for my $block ( _getopt_blocks($source) ) {
        while ( $block =~ /'([A-Za-z][A-Za-z0-9_-]*(?:\|[A-Za-z][A-Za-z0-9_-]*)*)(!|\+|=[sif][\@\%]?|:[sif][\@\%]?)?'\s*=>/g ) {
            my ( $names, $kind ) = ( $1, $2 // '' );
            for my $name ( split /\|/, $names ) {
                $options{ length($name) == 1 ? "-$name" : "--$name" } = 1;
                $options{"--no-$name"} = 1 if $kind eq '!' && length($name) > 1;
            }
        }
    }
    return \%options;
}

# The wrapper call site carries the specifications, the forwarding
# call carries none, and a comment example specifies nothing. The
# literal backslash string in the direct call is there on purpose:
# the quote scanner steps over the character a backslash escapes,
# so in '\\' the first backslash steps over the second and the
# closing quote is the close, in either quote style. A scanner
# that missed that close would swallow the specifications after it.
is_deeply(
    [   sort keys %{
            _option_names_in(
                join "\n",
                q{_get_options_from_array( \@argv, 'paths-only=s' => \$paths_only, 'c|create:s' => \$create );},
                q{return Getopt::Long::GetOptionsFromArray(@_);},
                q{# _get_options_from_array( \@argv, 'phantom=s' => \$phantom );},
                q{GetOptionsFromArray( \@argv, 'first=s' => '\\\\', 'after-backslash=s' => \$after, 'dry-run!' => \$dry );},
                q{GetOptionsFromArray( \@argv, 'quoted=s' => "\\\\", 'after-double=s' => \$double );},
            )
        }
    ],
    [   qw(--after-backslash --after-double --create --dry-run --first
          --no-dry-run --paths-only --quoted -c)
    ],
    'gate probe: wrapper and direct specifications are enumerated, a '
      . 'literal backslash string hides none of them, and a comment '
      . 'example specifies nothing'
);

{
    my %options;
    my @sources = ( map { $module_parts{$_}{code} } @modules );
    push @sources, map { $_->{text} }
      grep { !$internal_commands{ $_->{command} } } @core_sections;
    for my $source (@sources) {
        $options{$_} = 1 for keys %{ _option_names_in($source) };
    }
    # Manual parsers: option literals compared against an argument.
    my @manual = (
        $bin_code,
        $module_parts{ _path('lib/Developer/Dashboard/CLI/Ticket.pm') }{code},
        $module_parts{ _path('lib/Developer/Dashboard/CLI/Upgrade.pm') }{code},
    );
    for my $source (@manual) {
        $options{$_} = 1 for $source =~ /eq '(--[a-z][a-z0-9-]*|-[A-Za-z])'/g;
    }
    # The ps1 engine's own option table; its two booleans also take
    # the --no- spelling, which the catalogue must name.
    my $ps1 = _slurp( _path('xlib/Ps1Engine.h') );
    my ($table) = $ps1 =~ /static const char \*names\[\d+\] = \{([^}]*)\}/;
    my @ps1_names = ( $table // '' ) =~ /"([a-z][a-z0-9-]*)"/g;
    cmp_ok( scalar @ps1_names, '>=', 5, 'CLI options: the ps1 option table still parses' );
    $options{"--$_"} = 1 for @ps1_names;
    $options{'--no-color'}         = 1;
    $options{'--no-no-indicators'} = 1;

    my @units   = sort keys %options;
    my @missing = grep { !$corpus_options{$_} } @units;
    _judge( 'CLI options', scalar @units, \@missing, 60 );
}

# ---- 5. Configuration keys ------------------------------------------

# Every literal hash key in every subscript chain read off a
# configuration carrying variable. The whole chain is walked, not
# the first two levels: a key is a setting however it is spelled,
# so quoted and bare keys count alike at any depth, whitespace
# around an arrow or inside the braces changes nothing, and an array
# step or a computed subscript in the middle does not hide the
# literal keys after it. A scan that took an unquoted parent only
# enumerated $cfg->{web}{new_probe} and missed the equivalent
# $cfg->{'web'}{new_probe} altogether. A subscript holding nested
# braces ends the chain there; the keys before it still count.
sub _configuration_keys_in {
    my ($text) = @_;
    my @variables = qw(cfg config merged global repo web watchdog claude docker
      job entry provider action indicator collector permissions manifest
      settings overlay service addon mode defaults claude_conf docker_cfg
      web_settings rotation);
    my $variable = join '|', @variables;
    my $segment  = qr/\{[^{}]*\}|\[[^\[\]]*\]/;
    my %keys;
    while ( $text =~ /\$(?:$variable)\b\s*->\s*($segment(?:\s*(?:->\s*)?$segment)*)/g ) {
        my $chain = $1;
        while ( $chain =~ /\{([^{}]*)\}/g ) {
            my $inside = $1;
            if ( $inside =~ /\A\s*(?:'([A-Za-z_]\w*)'|"([A-Za-z_]\w*)"|([A-Za-z_]\w*))\s*\z/ ) {
                $keys{ $1 // $2 // $3 } = 1;
            }
        }
    }
    return sort keys %keys;
}

is_deeply(
    [   _configuration_keys_in(
            join "\n",
            q{my $a = $cfg->{web}{bare_parent};},
            q{my $b = $cfg->{'web'}{quoted_parent};},
            q{my $c = $cfg -> { "web" } -> { spaced }{ deeper_still };},
            q{my $d = $cfg->{servers}[0]{after_array_step};},
            q{my $e = $cfg->{$computed}{after_computed};},
            q{my $f = $cfg2->{not_a_configuration_variable};},
            q{my $g = $claude_conf->{longer_variable_name};},
        )
    ],
    [   qw(after_array_step after_computed bare_parent deeper_still
          longer_variable_name quoted_parent servers spaced web)
    ],
    'gate probe: quoted, bare, spaced and deep configuration keys are all '
      . 'enumerated, and a lookalike variable is not'
);

# One verdict per key name, however many files read it: the
# denominator counts keys, so the missing list must count keys too,
# with every reading file named on the one entry. A per-file entry
# would report more undocumented keys than there are.
sub _config_key_verdict {
    my ( $keys, $excluded, $words ) = @_;
    my %files;
    for my $unit ( sort keys %$keys ) {
        next if $excluded->{$unit};
        my ( $file, $key ) = split /\0/, $unit;
        $files{$key}{$file} = 1;
    }
    my @missing = map { "$_ (read in " . join( ', ', sort keys %{ $files{$_} } ) . ')' }
      grep { !$words->{$_} } sort keys %files;
    return ( scalar keys %files, \@missing );
}

is_deeply(
    [ _config_key_verdict(
        {   "a.pm\0shared" => 1, "b.pm\0shared" => 1,
            "a.pm\0named"  => 1, "a.pm\0state"  => 1,
        },
        { "a.pm\0state" => 1 },
        { named => 1 },
    ) ],
    [ 2, ['shared (read in a.pm, b.pm)'] ],
    'gate probe: a configuration key read in two files is one unit and one missing entry'
);

{
    my %keys;
    my @sources = ( map { [ _relative($_), $module_parts{$_}{code} ] } @modules );
    push @sources, [ 'share/private-cli/_dashboard-core', $core ];
    for my $source (@sources) {
        my ( $file, $text ) = @$source;
        $keys{"$file\0$_"} = 1 for _configuration_keys_in($text);
    }
    # Computed, state and in-memory fields sharing a configuration
    # variable, per file and key so a public key of the same name
    # elsewhere still owes documentation:
    #   WebSocket $cfg is the in-memory server state, not a file.
    #   IndicatorStore collector_name and managed_by_collector are
    #     fields the collector sync writes into indicator state.
    #   Config config_write_location is an annotation PathRegistry
    #     adds to a resolved entry. SkillManager has_indicator is
    #     counted for a listing. PathRegistry masked marks a shadowed
    #     layer entry in memory. TempSteward starttime is its own
    #     registry record.
    my %excluded = map { $_ => 1 } (
        ( map { "lib/Developer/Dashboard/WebSocket.pm\0$_" }
              qw(chan_registry chan_setup ctx_run listener_fd wg wide_open) ),
        "lib/Developer/Dashboard/IndicatorStore.pm\0collector_name",
        "lib/Developer/Dashboard/IndicatorStore.pm\0managed_by_collector",
        "lib/Developer/Dashboard/Config.pm\0config_write_location",
        "lib/Developer/Dashboard/SkillManager.pm\0has_indicator",
        "lib/Developer/Dashboard/PathRegistry.pm\0masked",
        "lib/Developer/Dashboard/Platform/TempSteward.pm\0starttime",
    );
    my @stale = grep { !$keys{$_} } sort keys %excluded;
    is_deeply( \@stale, [], 'configuration keys: no stale exclusion' )
      or diag join "\n  ", '', map { s/\0/ /r } @stale;
    my ( $units, $missing ) = _config_key_verdict( \%keys, \%excluded, \%corpus_words );
    _judge( 'configuration keys', $units, $missing, 80 );
}

# ---- 6. Environment variables ---------------------------------------

{
    my %variables;
    my @sources;
    for my $path (@modules) {
        my ($code) = _split_pod( _slurp($path), 0 );
        push @sources, [ _relative($path), $code ];
    }
    push @sources, [ 'bin/d2', $bin_code ];
    for my $path (
        _files_under( 'share/private-cli', qr/./ ),
        _files_under( 'script',            qr/./ ),
        map { _path($_) } qw(app.psgi install.sh install.ps1),
      )
    {
        push @sources, [ _relative($path), _slurp($path) ] if -f $path;
    }
    for my $source (@sources) {
        my ( $file, $text ) = @$source;
        my @names = (
            $text =~ /\$ENV\{\s*['"]?([A-Za-z_][A-Za-z0-9_]*)['"]?\s*\}/g,
            $text =~ /\$env:([A-Za-z_][A-Za-z0-9_]*)/g,
            $text =~ /\$\{?(DD_[A-Z0-9_]+|DEVELOPER_DASHBOARD_[A-Z0-9_]+)\}?/g,
        );
        $variables{$_}{$file} = 1 for @names;
    }
    # Internal markers and seams (set by the product for its own
    # children, never a setting), test-only overrides, and CI or
    # maintainer-script variables. Counted here, never published as
    # product settings, and never folded into the headline.
    my %excluded = map { $_ => 1 } qw(
      DEVELOPER_DASHBOARD_COLLECTOR_SUPERVISOR
      DEVELOPER_DASHBOARD_DEPENDENCY_MANIFEST
      DEVELOPER_DASHBOARD_INSTALL_STACK
      DEVELOPER_DASHBOARD_LOOP_NAME
      DEVELOPER_DASHBOARD_LOOP_RUNTIME
      DEVELOPER_DASHBOARD_LOOP_STATUS
      DEVELOPER_DASHBOARD_REPO_LIB
      DEVELOPER_DASHBOARD_SKIP_SKILL_REGISTRY
      DEVELOPER_DASHBOARD_SYSTEM_MENU_SERVICE_TOKEN
      DEVELOPER_DASHBOARD_WEB_SERVICE
      DEVELOPER_DASHBOARD_WEB_SSL
      DEVELOPER_DASHBOARD_WEB_WORKERS
      DD_PRODUCT_STEWARD_CHILD
      DD_PRODUCT_STEWARD_OWNER_PID
      DD_PRODUCT_STEWARD_OWNER_STARTTIME
      DD_STATE_ROOT_USER
      DD_INSTALL_OS_OVERRIDE
      DD_INSTALL_DEBIAN_VERSION_ID
      DD_INSTALL_UBUNTU_VERSION_ID
      DD_TEST_ALPINE DD_TEST_DEBIAN_LIKE DD_TEST_FEDORA DD_TEST_OS
      HARNESS_ACTIVE
      DD_INSTALL_JENKINS DD_INSTALL_JENKINS_AGENT_ROOT
      DD_INSTALL_JENKINS_JAVA DD_INSTALL_JENKINS_LIST_DIR
      DD_CPAN_AUDIT_ALLOW_EXTERNAL_ROOT GIT_INDEX_FILE
      _PORT
    );
    # _PORT stands in that list under protest, named so it is not
    # silent: Web::App reads it for the local bookmark token check
    # and nothing in the product sets it, only tests do. If it is
    # ever set for real it is a product variable and leaves the list.
    my @stale = grep { !$variables{$_} } sort keys %excluded;
    is_deeply( \@stale, [], 'environment variables: no stale exclusion' ) or diag "@stale";
    my @units = grep { !$excluded{$_} } sort keys %variables;
    my @missing = map { "$_ (read in " . join( ', ', sort keys %{ $variables{$_} } ) . ')' }
      grep { !$corpus_words{$_} } @units;
    _judge( 'environment variables', scalar @units, \@missing, 70 );
}

done_testing();
