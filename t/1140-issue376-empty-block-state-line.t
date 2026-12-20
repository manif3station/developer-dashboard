# Issue 376 pins: the empty block state line names the labelling fact.
#
# A block is labelled from its first line's directive, and the
# page says so on a filled block's card: "Present - first line
# labels the block". A present, empty block's card said only
# "Present - empty", while its field visibly contains one line,
# its label - a line a fresh user can read as leftover content
# and delete, unlabelling the block in the act of tidying it.
# The ticket gives the empty case the full wording: "Present -
# empty, first line labels the block", as the state text for any
# present-but-empty block, with the specification carrying the
# same wording in the same change. These pins hold the state
# function the page runs, and the specification in both its
# forms, to that wording, and the filled case unchanged.

use strict;
use warnings;

use Test::More;

use Capture::Tiny qw(capture);
use FindBin qw($Bin);
use File::Spec;
use File::Temp qw(tempdir);
use JSON::XS ();

use lib File::Spec->catdir( $Bin, '..', 'lib' );

my $ROOT = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );

my $NEW = 'Present - empty, first line labels the block';
my $OLD = 'Present - empty';
my $FILLED = 'Present - first line labels the block';

sub slurp {
  my ($path) = @_;
  open( my $fh, '<', $path ) or die "read $path: $!";
  local $/;
  my $text = <$fh>;
  close($fh);
  return defined $text ? $text : '';
}

# The specification, JSON form: the STASH block's head state
# text carries the new wording.
{
  my $spec_path = File::Spec->catfile( $ROOT, 'design', 'issue349',
    'spec-issue349-editor-workspace.json' );
  my $spec = JSON::XS->new->decode( slurp($spec_path) );
  my $blocks = $spec->{regions}{centre_column}{blocks};
  is( $blocks->[2]{head_state_text}, $NEW,
    'specification JSON: the STASH head state text is the new wording' );
  # Moved under issue 624: the single-line TITLE is an input
  # with its prefix stripped, so its state line no longer
  # points at a first line that is not there.
  is( $blocks->[0]{head_state_text}, 'Present - the title of the page',
    'specification JSON: the TITLE head state text is the title of the page' );
}

# The specification, MD form: the STASH bullet carries the
# same wording.
{
  my $md = slurp( File::Spec->catfile( $ROOT, 'design', 'issue349',
      'spec-issue349-editor-workspace.md' ) );
  my ($stash) = grep { /STASH, head state text/ } split /\n/, $md;
  ok( $stash && index( $stash, qq{"$NEW"} ) >= 0,
    'specification MD: the STASH bullet carries the new wording' );
}

# The state function the served page runs, evaluated as it
# ships: the functions it is built from, lifted out of
# App.pm and run under node against empty and filled texts.
# Issue 633, keeping 624's no-shell rule: cmd.exe has no command
# builtin and no /dev/null, and an extensionless Windows node
# cannot spawn by path. The driver runs list-form, captured.
# A regular executable by its platform name (t/1177 shape):
# the shared resolver tests -f, so a non-executable node first
# on PATH was selected and spawned unusable though a good node
# stood later (CodeRabbit, 633).
my $NODE;
{
  my $name = $^O eq 'MSWin32' ? 'node.exe' : 'node';
  for my $dir ( File::Spec->path ) {
    next if !defined $dir || $dir eq '' || $dir eq '.';
    my $candidate = File::Spec->catfile( $dir, $name );
    if ( -f $candidate && -x $candidate ) { $NODE = $candidate; last }
  }
}
SKIP: {
  BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the node cells cannot run, and their skip is not a pass') if $ENV{DD_REQUIRE_NODE} && !$NODE;
  skip 'node is not available', 8 unless $NODE;

  my $app = slurp( File::Spec->catfile( $ROOT, 'lib', 'Developer',
      'Dashboard', 'Web', 'App.pm' ) );
  my $js = '';
  # ddDirectiveName stands in the lift from issue 624: the
  # single-line TITLE conditional reads the directive, and a
  # driver without it would die undefined rather than judge.
  for my $name (qw(ddTrimSectionText ddBlockBody ddDirectiveName ddBlockStateText)) {
    my ($fn) = $app =~ /(function \Q$name\E\b.*?\n\})/s;
    ok( $fn, "App.pm carries $name" ) or $js = undef;
    $js .= "$fn\n" if $fn;
  }
  skip 'the state functions were not all found', 4 unless $js;

  my $dir = tempdir( CLEANUP => 1 );
  my $driver = File::Spec->catfile( $dir, 'state.js' );
  open( my $fh, '>', $driver ) or die "write $driver: $!";
  print {$fh} $js;
  print {$fh} <<'JS';
const cases = ['', '   \n  ', 'STASH: \n', 'LABEL: hello\nsome body\n'];
console.log(JSON.stringify(cases.map((c) => ddBlockStateText(c))));
JS
  close($fh);
  my ( $out, $err, $node_status ) = capture { system( $NODE, $driver ) };
  diag("node driver status $node_status: $err") if $node_status;
  my $got = eval { JSON::XS->new->decode($out) };
  is( $got->[0], $NEW, 'an empty block reads the new state line' );
  isnt( $got->[0], $OLD, 'an empty block no longer reads the old state line' );
  is( $got->[1], $NEW, 'a whitespace-only block reads the new state line' );
  is( $got->[3], $FILLED, 'a filled block state line stands unchanged' );
}

done_testing();

__END__

=head1 NAME

t/1140-issue376-empty-block-state-line.t - pins for the empty block state line that names the labelling fact

=head1 PURPOSE

Pin that the Editor Workspace state line for a present, empty
block reads "Present - empty, first line labels the block",
that the conformance specification carries the same wording
in both its forms, and that the filled block's state line
stands unchanged.

=head1 WHY IT EXISTS

Issue 376: the empty block's card omitted the one fact its
only visible line needs - that the first line labels the
block - so the label line could be read as leftover content
and deleted. The pins hold the wording where the ticket puts
it: in the state function the page runs and in the
specification, in the same change.

=head1 WHEN TO USE

Run when the Editor Workspace block state text or the issue
349 conformance specification changes, and as part of the
issue 376 branch proof.

=head1 HOW TO USE

Run it with prove from the repository root. It reads the
specification files and App.pm from the checkout beside it
and evaluates the shipped state functions under node,
skipping that part when node is not available.

=head1 WHAT USES IT

The issue 376 test branch, and the branch proofs that run
the t/ suite.

=head1 EXAMPLES

    prove -Ilib t/1140-issue376-empty-block-state-line.t

=cut
