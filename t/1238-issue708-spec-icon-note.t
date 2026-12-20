use strict;
use warnings;

# Issue 708: spec pair trued to 687 ICON rail. t/1163 test 15 is
# the main red (served string equality); this file pins only the
# update notes, scoped to the note itself, and history.

use FindBin qw($Bin);
use JSON::XS ();
use Test::More;

my $dir = "$Bin/../design/issue349";
my ( $json_raw, $md );
for my $pair ( [ \$json_raw, 'spec-issue349-editor-workspace.json' ],
               [ \$md,       'spec-issue349-editor-workspace.md' ] ) {
    open my $fh, '<', "$dir/$pair->[1]" or die "$pair->[1]: $!";
    local $/;
    ${ $pair->[0] } = <$fh>;
}
my $spec = eval { JSON::XS->new->decode($json_raw) };
ok( $spec, 'premise: JSON spec parses' ) or diag $@;
ok( length( $md // '' ) > 1000, 'premise: markdown spec stands' );
my ($icon) = grep { ( $_->{name} // '' ) eq 'ICON' }
  @{ $spec->{regions}{left_rail}{entries} || [] };
ok( $icon, 'premise: ICON rail entry found' );

# Note text scoped to the note itself, never the whole file.
my $jnote = $spec->{check_notes}{issue_708_update};
my ($mnote) = ( $md // '' ) =~ /^(Update, issue 708\b.*?)(?:\r?\n\r?\n|\z)/ms;

for my $case ( [ JSON => $jnote ], [ markdown => $mnote ] ) {
    my ( $form, $note ) = @$case;
    ok( defined $note && $note =~ /\S/, "$form issue 708 update note exists and is not empty" );
    $note //= '';
    like( $note, qr/\b687\b/,            "$form note names issue 687" );
    like( $note, qr/\bICON\b/,           "$form note names ICON" );
    like( $note, qr/click to add/i,      "$form note: click to add" );
    like( $note, qr/pointer/i,           "$form note: pointer affordance" );
    like( $note, qr/underline/i,         "$form note: underline affordance" );
    like( $note, qr/Tab never creates/i, "$form note: Tab never creates it" );
}

# History untouched: 370 note keeps its original sentence.
my $j370 = $spec->{check_notes}{issue_370_update} // '';
my ($m370) = ( $md // '' ) =~ /^(Update, issue 370\b.*?)(?:\r?\n\r?\n|\z)/ms;
like( $j370, qr/"An icon for the page\."/, 'control: JSON 370 history keeps original sentence' );
like( $m370 // '', qr/"An icon for the page\."/, 'control: markdown 370 history keeps original sentence' );

done_testing();

__END__

=head1 NAME

t/1238-issue708-spec-icon-note.t - 708 spec update notes

=head1 PURPOSE

Pins the issue 708 update notes in both spec forms, scoped
to each note, with 370 history kept.

=head1 WHY IT EXISTS

t/1163 alone would let a string-only fix pass while the
affordance note stayed missing.

=head1 WHEN TO USE

Every spec-pair or editor rail proof.

=head1 HOW TO USE

prove -Ilib t/1238-issue708-spec-icon-note.t

=head1 WHAT USES IT

The 708 pair, pin attack, hostile read and proof legs.

=head1 EXAMPLES

Missing or empty 708 note reds its own cells, never skips.

=cut
