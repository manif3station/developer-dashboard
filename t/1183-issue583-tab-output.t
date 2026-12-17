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
my @specs = defined $list_block ? ( $list_block =~ /'([A-Za-z0-9|_-]+(?:=[a-z])?)'\s*=>/g ) : ();
is_deeply( \@specs, ['o|output=s'],
    'premise: the parser accepts exactly o|output, no other option' )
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
    'catalogued collector list options equal the parser accepted set' );

# The completion path the suite exercises. Collector names
# are supplied empty so no live store can stand in.
for my $case (
    [ '-',    [qw(--output -o)] ],
    [ '--o',  [qw(--output)] ],
    [ '-o',   [qw(-o)] ],
    [ '--',   [qw(--output --help)] ],
  )
{
    my ( $current, $wanted ) = @{$case};
    my @candidates = Developer::Dashboard::CLI::Complete::complete(
        words           => [ 'd2', 'collector', 'list', $current ],
        index           => 3,
        collector_names => sub { () },
    );
    for my $token ( @{$wanted} ) {
        ok( ( grep { $_ eq $token } @candidates ),
            "TAB d2 collector list $current offers $token" )
          or diag "candidates=@candidates";
    }
}

# Duplicate-key guard over %OPTIONS source text: the built
# hash has already lost any duplicate, so only source can
# judge it. The extractor is mutation-tested in place.
sub _options_keys {
    my ($text) = @_;
    my ($block) = $text =~ /my \%OPTIONS = \((.*?)\n\);/s;
    return () if !defined $block;
    return $block =~ /^\s*(?:'([^']+)'|([A-Za-z][\w-]*))\s*=>/mg;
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
ok( @keys > 30, 'premise: the %OPTIONS source block was read whole' )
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
    for my $context (@contexts) {
        my ( $command, $action ) = @{$context};
        my $text = eval { Developer::Dashboard::CLI::Help::help_text( $command, $action ) };
        next if !defined $text;
        my ($usage) = $text =~ /^Usage:\s+(.*)$/m;
        next if !defined $usage;
        my %offered = map { $_ => 1 }
          Developer::Dashboard::CLI::Help::options_for( $command, $action );
        my %seen;
        for my $token ( $usage =~ /(?<![\w-])(--[a-z][a-z-]*|-[a-zA-Z])(?![\w-])/g ) {
            next if $seen{$token}++;
            push @missing, "$command " . ( $action // '' ) . " $token"
              if !$offered{$token};
        }
    }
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
