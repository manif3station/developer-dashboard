#!/usr/bin/env perl
# Mechanical enumerator for the module / OOP documentation (issue 588).
#
# Method, stated so the lists can be re-derived rather than trusted:
# - A module is a lib/**/*.pm file; its name is its path under lib/.
# - Code is the file minus POD (=... to =cut), minus the __END__/__DATA__
#   tail, minus full-line comments. Heredoc bodies and string literals
#   are NOT removed, so a module name spelled in a string counts as a
#   reference; that is deliberate (dynamic require targets are strings)
#   and is why the output says "references", not "calls".
# - An edge A -> B exists when A's code spells B's full package name.
#   It is "load-only" when every spelling is a bare use, an empty
#   use () / qw() or a bare require. A nonempty import list counts
#   as a reference, since the imported subs are called unqualified:
#   qw(...), a quoted name, a parenthesised list and a list spread
#   over several lines all count, as does any spelling outside the
#   use or require statement itself. Short names, aliases and objects handed
#   in by a caller are invisible to this scan and are not claimed.
# - A constructor is a column-0 "sub new". A shared-guard user is a file
#   whose code spells require_paths_arg outside PathsRegistryArg itself.
# - A production caller is a reference from lib/, bin/d2, app.psgi or
#   share/private-cli/ code other than the module itself.
# - Cycles printed are two-module mutual references only.
#
# Usage: perl docs/coverage/enumerate-modules.pl [tree]
# Prints the markdown block carried in docs/wiki/Architecture.md between
# the generated-modules markers, plus the counts the pages quote.
use strict;
use warnings;
use File::Find ();

my $tree = $ARGV[0] // '.';

sub slurp { open my $fh, '<', $_[0] or die "$_[0]: $!"; local $/; <$fh> }

sub code_of {
    my ($text) = @_;
    $text =~ s/^__(?:END|DATA)__.*\z//ms;
    $text =~ s/^=[a-z].*?^=cut[^\n]*\n//gms;
    $text =~ s/^=[a-z].*\z//ms;
    $text =~ s/^[ \t]*#[^\n]*\n//gm;
    return $text;
}

my @files;
File::Find::find( sub { push @files, $File::Find::name if /\.pm\z/ }, "$tree/lib" );
@files = sort @files;
my ( %name_of, %code );
for my $f (@files) {
    ( my $rel = $f ) =~ s{\A\Q$tree\E/lib/}{};
    $rel =~ s{\.pm\z}{}; $rel =~ s{/}{::}g;
    $name_of{$f} = $rel;
    $code{$rel}  = code_of( slurp($f) );
}
my @names = sort values %name_of;
my %known = map { $_ => 1 } @names;
sub _module_of {
    my ($n) = @_;
    # Trim trailing segments (a sub or inner package) to a module.
    $n =~ s/::\w+\z// while length $n && !$known{$n};
    return $known{$n} ? $n : undef;
}

# True when the tail of a use statement, after the module name,
# carries a nonempty import list: qw(a b), 'a', ("a"), q(a) and
# the same spread over several lines. A bare use, a version on its
# own, () and an empty qw() are not imports.
sub _nonempty_import {
    my ($rest) = @_;
    $rest =~ s/#[^\n]*//g;
    $rest =~ s/\A\s*v?[\d._]+\b//;    # an optional version
    $rest =~ s/\s+//g;
    return 0 if $rest eq '' || $rest eq '()';
    return 0 if $rest =~ /\Aqw[^A-Za-z0-9_][^A-Za-z0-9_]\z/;
    return $rest =~ /[A-Za-z0-9_]/ ? 1 : 0;
}

sub edges_of {
    my ( $self, $text ) = @_;
    my %edge;
    my $note = sub {
        my ( $name, $load ) = @_;
        my $n = _module_of($name);
        return if !defined $n || $n eq $self;
        $edge{$n} = 'ref' if !$load;
        $edge{$n} //= 'load-only';
    };
    # Use and require statements first, each to its semicolon, so a
    # list spread over several lines is read whole and a spelling
    # later on the same line is not swallowed by the statement.
    $text =~ s{\b(use|require)\s+(Developer::Dashboard(?:::\w+)*)\b([^;]*);}{
        my ( $verb, $name, $rest ) = ( $1, $2, $3 );
        ( my $tail = $rest ) =~ s/#[^\n]*//g;
        my $load = ( $verb eq 'use' ? !_nonempty_import($tail)
                     : $tail !~ /\S/ ) ? 1 : 0;
        $note->( $name, $load );
        # A different module spelled inside the statement (an import
        # name, say) is still a spelling of that module.
        $note->( $1, 0 ) while $rest =~ /(Developer::Dashboard(?:::\w+)*)/g;
        ' ';
    }ges;
    $note->( $1, 0 ) while $text =~ /(Developer::Dashboard(?:::\w+)*)/g;
    return \%edge;
}

my %edges = map { $_ => edges_of( $_, $code{$_} ) } @names;

my @extra;
for my $p ( "$tree/bin/d2", "$tree/app.psgi" ) { push @extra, $p if -f $p }
File::Find::find( sub { push @extra, $File::Find::name if -f }, "$tree/share/private-cli" )
  if -d "$tree/share/private-cli";
my %caller;
for my $n (@names) {
    $caller{$_}++ for keys %{ $edges{$n} };
}
for my $p (@extra) {
    my $e = edges_of( '', code_of( slurp($p) ) );
    $caller{$_}++ for keys %$e;
}

my @ctors  = grep { $code{$_} =~ /^sub new\b/m } @names;
my @guard  = grep { $_ ne 'Developer::Dashboard::PathsRegistryArg'
    && $code{$_} =~ /\brequire_paths_arg\b/ } @names;
my @nocall = grep { !$caller{$_} } @names;
my @cycles;
for my $a (@names) {
    for my $b ( sort keys %{ $edges{$a} } ) {
        push @cycles, "$a <-> $b" if $a lt $b && $edges{$b}{$a};
    }
}

sub short { my $n = shift; $n =~ s/\ADeveloper::Dashboard(?:::)?//; $n eq '' ? 'Developer::Dashboard' : $n }

print "- Modules: ", scalar @names, "\n";
print "- Column-0 sub new: ", scalar @ctors, " (", join( ', ', map short($_), @ctors ), ")\n";
print "- require_paths_arg users: ", scalar @guard, " (", join( ', ', map short($_), @guard ), ")\n";
print "- No production reference at all: ", join( ', ', map short($_), @nocall ) || 'none', "\n";
print "- Two-module mutual references:\n";
print "  - ", join( ' <-> ', map short($_), split / <-> / ), "\n" for @cycles;
print "\n| Module | References (load-only marked) |\n| --- | --- |\n";
for my $n (@names) {
    my @e = map { short($_) . ( $edges{$n}{$_} eq 'load-only' ? ' (load-only)' : '' ) }
      sort keys %{ $edges{$n} };
    print "| ", short($n), " | ", ( join( ', ', @e ) || 'none' ), " |\n";
}
