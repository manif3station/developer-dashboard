use strict;
use warnings;

# Issue 583: TAB completion never offers collector list
# --output/-o because Help.pm %OPTIONS has no 'collector
# list' key, and %OPTIONS carries 'serve workers' twice.
# Parser audit (master 4fa789cf): share/private-cli/
# _dashboard-core collector list calls GetOptionsFromArray
# with the single spec 'o|output=s', so -o AND --output are
# both accepted (bin/d2 usage shows only -o; Help.pm usage
# is right), no other option is accepted, and leftover
# arguments die. -h/--help are the catalogue-wide help pair.

use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More;

use lib 'lib';

use Developer::Dashboard::CLI::Complete;
use Developer::Dashboard::CLI::Help;

my $root = File::Spec->catdir( $Bin, File::Spec->updir );
my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
chdir $home or die "Unable to chdir to $home: $!";

sub _slurp {
    my ($path) = @_;
    open my $fh, '<', $path or die "read $path: $!";
    local $/;
    my $text = <$fh>;
    close $fh;
    return defined $text ? $text : '';
}

# Parser premise, read from the dispatch source itself: the
# collector list block's only GetOptions spec list.
my $core = _slurp( File::Spec->catfile( $root, 'share', 'private-cli', '_dashboard-core' ) );
my ($list_block) = $core =~ /elsif \( \$action eq 'list' \) \{\s*\n\s*my \$output = 'table';(.*?)\n\s*my \@records/s;
ok( defined $list_block, 'premise: the collector list parser block stands in the core dispatch' );
# The call is asserted whole, whitespace-normalised, so a
# spec in any spelling the extractor below cannot read -
# 'verbose!', 'n+', 'x=s@', double-quoted - still reds here
# rather than passing unseen. Canonical spellings only:
# Getopt::Long also parses unambiguous abbreviations such
# as --ou, which no catalogue lists.
my ($call) = defined $list_block ? ( $list_block =~ /(GetOptionsFromArray\s*\(.*?\);)/s ) : ();
my $call_flat = defined $call ? $call : '';
$call_flat =~ s/\s+/ /g;
is( $call_flat, q{GetOptionsFromArray( \@ARGV, 'o|output=s' => \$output );},
    'premise: the parser call whole is the single o|output spec' );
my @specs = defined $list_block
  ? ( $list_block =~ /['"]([A-Za-z0-9|_-]+(?:=[a-z][@%]?|!|\+)?)['"]\s*=>/g ) : ();
is_deeply( \@specs, ['o|output=s'],
    'premise: the parser canonical option set is exactly o|output' )
  or diag "specs=@specs";
my @parser_tokens;
for my $spec (@specs) {
    $spec =~ s/=.*\z//;
    push @parser_tokens, map { length $_ == 1 ? "-$_" : "--$_" } split /\|/, $spec;
}

# The catalogue cell.
my @options = Developer::Dashboard::CLI::Help::options_for( 'collector', 'list' );
is_deeply( \@options, [qw(--output -o -h --help)],
    'collector list options are --output -o plus the help pair, catalogue order' )
  or diag "options=@options";
is_deeply(
    [ sort grep { $_ ne '-h' && $_ ne '--help' } @options ],
    [ sort @parser_tokens ],
    'catalogued collector list options equal the parser canonical set' );

# The completion path the suite exercises. Collector names
# are supplied empty so no live store can stand in. Candidate
# lists are exact, order included, so Complete pushing a
# stray option reds here, not only in the catalogue cell.
# Named follow-ups, not this ticket: alias contexts such as
# collector logs offer help flags only, --output= offers
# nothing, and option values are never completed.
for my $case (
    [ [qw(d2 collector list -)],          [qw(--output -o -h --help)] ],
    [ [qw(d2 collector list --o)],        [qw(--output)] ],
    [ [qw(d2 collector list -o)],         [qw(-o)] ],
    [ [qw(d2 collector list --)],         [qw(--output --help)] ],
    [ [qw(d2 collector list -o json -)],  [qw(--output -o -h --help)] ],
  )
{
    my ( $words, $wanted ) = @{$case};
    my @candidates = Developer::Dashboard::CLI::Complete::complete(
        words           => $words,
        index           => $#{$words},
        collector_names => sub { () },
    );
    is_deeply( \@candidates, $wanted,
        "TAB @{$words} offers exactly @{$wanted}" )
      or diag "candidates=@candidates";
}

# Duplicate-key guard over %OPTIONS source text: the built
# hash has already lost any duplicate, so only source can
# judge it. The extractor is mutation-tested in place.
sub _options_keys {
    my ($text) = @_;
    my ($block) = $text =~ /my \%OPTIONS = \((.*?)\n\);/s;
    return () if !defined $block;
    # Single-quoted, double-quoted or bare keys, at a line
    # start, after a comma or after the opening paren, so
    # two keys on one line are both read. Values carry no
    # fat comma, so every => in the block names a key.
    return $block =~ /(?:^|[,\n(])\s*(?:'([^']+)'|"([^"]+)"|([A-Za-z][\w-]*))\s*=>/g;
}

sub _duplicate_keys {
    my ($text) = @_;
    my @raw = _options_keys($text);
    my %count;
    $count{$_}++ for grep { defined $_ } @raw;
    return sort grep { $count{$_} > 1 } keys %count;
}

my $help = _slurp( File::Spec->catfile( $root, 'lib', 'Developer', 'Dashboard', 'CLI', 'Help.pm' ) );
my @keys = grep { defined $_ } _options_keys($help);
ok( @keys >= 45, 'premise: the %OPTIONS source block was read whole' )
  or diag 'keys=' . scalar @keys;
is_deeply( [ _duplicate_keys($help) ], [],
    'no duplicate key stands in %OPTIONS source' )
  or diag 'duplicates=' . join( ',', _duplicate_keys($help) );
is( scalar( grep { $_ eq 'serve workers' } @keys ), 1,
    'exactly one serve workers key in %OPTIONS source' );
{
    my $mutated = $help;
    $mutated =~ s/(my \%OPTIONS = \()/$1\n    'serve workers' => [qw(--host --port)],/
      or die 'mutation anchor missing';
    is_deeply( [ _duplicate_keys($mutated) ], ['serve workers'],
        'mutation: re-adding a duplicate serve workers reds the guard' );
}
for my $case (
    [ q{"serve workers" => [qw(--host)],}, 'serve workers', 'double-quoted duplicate' ],
    [ q{doctor => [qw(--fix)], files => [qw(-o)],}, 'doctor,files', 'two bare duplicates on one line' ],
  )
{
    my ( $injected, $wanted, $name ) = @{$case};
    my $mutated = $help;
    $mutated =~ s/(my \%OPTIONS = \()/$1\n    $injected/
      or die 'mutation anchor missing';
    is( join( ',', _duplicate_keys($mutated) ), $wanted,
        "mutation: $name reds the guard" );
}
is_deeply(
    [ Developer::Dashboard::CLI::Help::options_for( 'serve', 'workers' ) ],
    [qw(--host --port -h --help)],
    'serve workers options unchanged' );

# Usage-versus-catalogue guard: every option token named in
# a command or action usage line must be offered by
# options_for. Audited on master: collector list was the
# only miss, so no exclusions stand.
{
    my @missing;
    my @contexts;
    for my $command ( Developer::Dashboard::CLI::Help::command_names() ) {
        push @contexts, [ $command, undef ];
        push @contexts, map { [ $command, $_ ] }
          Developer::Dashboard::CLI::Help::actions_for($command);
    }
    push @contexts, map { [ 'docker development', $_ ] }
      Developer::Dashboard::CLI::Help::actions_for('docker development');

    # Count premises first: this guard judged 110 contexts,
    # 110 usage blocks and 134 tokens when hardened. A help
    # surface that dies wholesale, or a Usage format that
    # moves, must red here rather than pass on an empty
    # missing list having judged nothing.
    ok( @contexts >= 100, 'premise: at least 100 help contexts stand' )
      or diag 'contexts=' . scalar @contexts;
    my ( @dead, @usageless, %judged );
    my $tokens = 0;
    for my $context (@contexts) {
        my ( $command, $action ) = @{$context};
        my $where = $command . ( defined $action ? " $action" : '' );
        my $text = eval { Developer::Dashboard::CLI::Help::help_text( $command, $action ) };
        if ( !defined $text ) { push @dead, "$where: $@"; next; }

        # The whole Usage paragraph, not its first line, so a
        # wrapped usage string cannot hide an option below.
        my ($usage) = $text =~ /^Usage:\s+(.*?)(?:\n\s*\n|\z)/ms;
        if ( !defined $usage ) { push @usageless, $where; next; }
        my %offered = map { $_ => 1 }
          Developer::Dashboard::CLI::Help::options_for( $command, $action );
        my %seen;

        # Digits and single-dash long forms included, so --x1
        # and -output are judged, not skipped by the regex.
        for my $token ( $usage =~ /(?<![\w-])(--[a-zA-Z][\w-]*|-[a-zA-Z][\w-]*)(?![\w-])/g ) {
            next if $seen{$token}++;
            $tokens++;
            $judged{"$where $token"} = 1;
            push @missing, "$where $token" if !$offered{$token};
        }
    }
    is_deeply( \@dead, [], 'premise: help_text answers for every context' )
      or diag join( "\n", @dead );
    is_deeply( \@usageless, [], 'premise: every context carries a Usage block' )
      or diag join( "\n", @usageless );
    ok( $tokens >= 120, 'premise: at least 120 usage option tokens were judged' )
      or diag "tokens=$tokens";
    ok( $judged{'collector list --output'} && $judged{'collector list -o'},
        'premise: collector list --output and -o were among the tokens judged' );
    is_deeply( \@missing, [],
        'every usage-line option is offered by the completion catalogue' )
      or diag join( "\n", @missing );
}

# Neighbours: the other collector actions keep their sets.
is_deeply(
    [ Developer::Dashboard::CLI::Help::options_for( 'collector', 'log' ) ],
    [qw(-t -f -n --tail -h --help)], 'collector log options unchanged' );
ok( ( grep { $_ eq '--output' }
        Developer::Dashboard::CLI::Help::options_for( 'collector', 'stop' ) ),
    'collector stop still offers --output' );

done_testing();

__END__

=head1 NAME

t/1183-issue583-tab-output.t - collector list completion offers the parser options, and the option catalogue carries no duplicate key

=head1 PURPOSE

Pin issue 583: options_for for collector list offers
--output and -o exactly as the parser accepts them, TAB
completion offers both spellings under their prefixes,
the %OPTIONS source carries no duplicate key with the
guard mutation-tested in place, serve workers is
unchanged, and every usage-line option in the whole
catalogue is offered by completion.

=head1 WHY IT EXISTS

Help.pm %OPTIONS had no collector list entry, so
completion offered help flags only although the parser
spec o|output=s accepts both spellings; bin/d2 usage
shows only -o, which is why the parser was audited before
pinning. The same hash carried serve workers twice, a
silent data integrity trap only source text can judge.

=head1 WHEN TO USE

On any change to Help.pm %OPTIONS, command usage lines,
the collector list parser, or completion option context.

=head1 HOW TO USE

    prove -Ilib -Iblib/lib -Iblib/arch \
      t/1183-issue583-tab-output.t

In process; collector names are supplied empty, no live
store or shell is needed. The parser premise reads the
dispatch source block, so a parser option change reds
the equality cell until the catalogue follows.

=head1 WHAT USES IT

The issue 583 branch, its second-tester pin check,
hostile read and proofs.

=head1 EXAMPLES

Red on master 4fa789cf for the catalogue, completion,
duplicate and usage-guard cells; parser premises,
mutation and neighbour guards green. Re-adding a
duplicate key or dropping a usage option from %OPTIONS
reds the guards by name.

=cut
