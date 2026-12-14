# Issue 399 pins: the coverage-gate stub fixtures run on native Windows.
#
# The stub fixtures in t/1133, t/148 and t/149 build PATH with the Unix
# separator and write extensionless shebang stubs, so on a native Windows
# host with Devel::Cover installed the stubs cannot be invoked: the PATH
# entry is malformed and Windows cannot execute an extensionless script
# launched by bare name through the gate's system(@command). The team's
# Windows boxes carry no Devel::Cover by design, so no current leg reaches
# the failure; the defect is latent and conditional, staged by Amara from
# a CodeRabbit Minor on PR 396 and ticketed as issue 399.
#
# These pins are a platform-aware construction read, the evidence shape
# the ticket's acceptance names: they read the three fixtures' sources
# and hold each one to the portable construction - every PATH and
# PERL5LIB join goes through $Config::Config{path_sep} with no literal
# colon join standing, and the stub builder writes a launchable .bat
# twin beside each stub for MSWin32 (the gate launches through system(),
# which hands a .bat to cmd and waits - the t/07 javac.bat precedent).
# On Unix the construction is inert: path_sep is the colon and the twins
# are files the Unix launch never touches, so the three fixtures must
# also keep passing whole unchanged - that half is their own runs.
#
# The twin pin judges the write, not the words around it (CodeRabbit
# Minor on PR 405, accepted on Amara's staging): the explanatory comment
# above each twin write itself names MSWin32 and .bat, so a text match
# passes on the comment alone with the write removed - proved by a
# mutation run during the staging. The pin therefore strips comment
# lines from the builder's source and requires an executable write
# whose target carries .bat inside the MSWin32 guard block, in either
# of the two constructions the fixtures use (write_file, or open with
# a write mode).
#
# And it judges the destination operand, not the whole statement
# (second CodeRabbit Minor on PR 405, also accepted on Amara's
# staging): t/149's twin open carries "$path.bat" again in its own
# or die diagnostic, so a statement-wide match passed with the
# destination changed to the extensionless "$path" - again proved by
# a mutation run. The matchers below therefore capture only the
# destination operand of each construction: write_file's first
# argument, and the operand after open's write mode.

use strict;
use warnings;

use File::Spec;
use FindBin qw($Bin);
use Test::More;

# Purpose: read one fixture's whole source.
# Input: the fixture's file name under t/.
# Output: its source text; dies if it cannot be read.
sub fixture_source {
    my ($name) = @_;

    my $path = File::Spec->catfile( $Bin, $name );
    open my $handle, '<', $path or die "cannot read $path: $!";
    my $source = do { local $/; <$handle> };
    close $handle or die "cannot close $path: $!";

    return defined $source ? $source : '';
}

# Purpose: cut one named sub's body out of a fixture's source, so a pin
# can hold the stub builder itself and not a stray mention elsewhere.
# The cut is brace-counted from the sub's opening brace, with heredoc
# bodies and quoted spans set aside while counting: a lazy match to
# the first column-0 closing brace would truncate the scope if the sub
# ever grew a heredoc carrying a brace at column 0 (Q finding on PR
# 405, not accepted as a defect on the standing files - every inner
# block in them closes indented - and hardened here as robustness).
# Input: the source text and the sub's name.
# Output: the sub's text, or an empty string when the sub is absent.
sub sub_body {
    my ( $source, $name ) = @_;

    my $start = index( $source, "sub $name {" );
    return '' if $start < 0;

    my @lines = split /(?<=\n)/, substr( $source, $start );
    my $body  = '';
    my $depth = 0;
    my $seen_open = 0;
    my @heredoc;

    for my $line (@lines) {
        $body .= $line;

        if (@heredoc) {
            shift @heredoc if $line =~ /^\Q$heredoc[0]\E\r?\n?$/;
            next;
        }

        while ( $line =~ /<<\s*(?:'(\w+)'|"(\w+)"|(\w+))/g ) {
            push @heredoc, defined $1 ? $1 : defined $2 ? $2 : $3;
        }

        my $scrub = $line;
        $scrub =~ s/"(?:\\.|[^"\\])*"//g;
        $scrub =~ s/'(?:\\.|[^'\\])*'//g;
        $scrub =~ s/#.*$//;

        my $opens  = () = $scrub =~ /\{/g;
        my $closes = () = $scrub =~ /\}/g;
        $seen_open = 1 if $opens;
        $depth += $opens - $closes;

        last if $seen_open && $depth == 0;
    }

    return $seen_open && $depth == 0 ? $body : '';
}

# Purpose: judge whether a builder's source carries an executable .bat
# twin write under its MSWin32 guard, with comment lines stripped first
# so the words around the write cannot satisfy the pin on their own,
# and only the write's destination operand judged, so a .bat named in
# the body text or in an or die diagnostic cannot satisfy it either.
# Input: the builder's source text.
# Output: true when a write_file whose first argument carries .bat, or
# an open-for-write whose filename operand carries .bat, stands inside
# the guard's block; false otherwise.
sub executable_twin_write {
    my ($scope) = @_;

    my $code = join "\n", grep { !/^\s*#/ } split /\n/, $scope;

    return 0 if $code !~ /\$\^O eq 'MSWin32'/;
    my $guard = index( $code, q{$^O eq 'MSWin32'} );
    my $open  = index( $code, '{', $guard );
    return 0 if $open < 0;

    my $depth = 0;
    my $end;
    for ( my $i = $open; $i < length $code; $i++ ) {
        my $char = substr( $code, $i, 1 );
        $depth++ if $char eq '{';
        if ( $char eq '}' ) {
            $depth--;
            if ( $depth == 0 ) { $end = $i; last }
        }
    }
    return 0 if !defined $end;

    my $block = substr( $code, $open, $end - $open );

    if ( $block =~ /write_file\s*\(\s*([^,]+),/s ) {
        return 1 if $1 =~ /\.bat/;
    }
    if ( $block =~ /open\s+[^,;]+,\s*'>'\s*,\s*("[^"]*"|'[^']*'|\$[\w\{\}]+)/s ) {
        return 1 if $1 =~ /\.bat/;
    }
    return 0;
}

my %fixture = (
    '1133' => '1133-coverage-gate-default-jobs.t',
    '148'  => '148-coverage-gate-entrypoint.t',
    '149'  => '149-coverage-gate-moving-target.t',
);

for my $key ( sort keys %fixture ) {
    my $source = fixture_source( $fixture{$key} );

    ok(
        $source !~ /':'\s*\.\s*\$ENV\{(?:PATH|PERL5LIB)\}/,
        "t/$key joins no PATH or PERL5LIB value with a literal colon"
    );

    ok(
        $source =~ /\$Config::Config\{path_sep\}/
          && $source =~ /(?:\.\s*\$Config::Config\{path_sep\}|\$Config::Config\{path_sep\}\s*\.)/,
        "t/$key builds its PATH join through \$Config::Config{path_sep}"
    );

    # The twin write must live where the stubs are built: inside
    # build_stub_path for t/1133 and t/148, inside _write_stub for
    # t/149 - and it must be a write, judged with comments stripped.
    my $scope =
      $key eq '149'
      ? sub_body( $source, '_write_stub' )
      : sub_body( $source, 'build_stub_path' );

    ok(
        executable_twin_write($scope),
        "t/$key writes a .bat twin beside each stub for MSWin32"
    );
}

done_testing();

__END__

=head1 NAME

t/1136-coverage-gate-fixture-windows.t - pins for the coverage-gate stub fixtures on native Windows

=head1 PURPOSE

Holds the three coverage-gate stub fixtures (t/1133, t/148, t/149) to the
portable construction issue 399 requires: platform-separator PATH and
PERL5LIB joins, and launchable .bat stub twins for native Windows,
evidenced by a construction read of the fixtures' sources.

=cut
