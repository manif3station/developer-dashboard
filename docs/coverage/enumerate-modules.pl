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
#   It is "load-only" when every spelling is an empty use () or bare require (an import list counts as a reference, since the imported subs are called unqualified), and
#   a plain reference otherwise. Short names, aliases and objects handed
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
sub edges_of {
    my ( $self, $text ) = @_;
    my %edge;
    for my $line ( split /\n/, $text ) {
        # An import list (qw(...)) is a real use of the module's subs;
        # only an empty use () / bare require spelling is load-only.
        my $load = ( $line =~ /\b(?:use|require)\b/ && $line !~ /\bqw[({\[]/ ) ? 1 : 0;
        while ( $line =~ /(Developer::Dashboard(?:::\w+)*)/g ) {
            my $n = $1;
            # Trim trailing segments (a sub or inner package) to a module.
            $n =~ s/::\w+\z// while length $n && !$known{$n};
            next if !$known{$n} || $n eq $self;
            $edge{$n} = 'ref' if !$load;
            $edge{$n} //= 'load-only';
        }
    }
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
