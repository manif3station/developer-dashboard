use strict;
use warnings;

# Issue 403 pins: a missing TITLE or STASH section serves a
# purpose line in the editor rail, never the bare state line.
# The ruled lines (recorded on the issue): TITLE serves "The
# title of the page." and STASH serves "Data the page keeps
# for its code to read." The conformance spec pair carries the
# same two lines for the missing states, and every other
# entry's line stands byte-for-byte as at master, except
# the HTML entry, whose missing line is issue 372's ruled
# "The visible page content."

use FindBin qw($Bin);
use File::Spec;
use JSON::XS ();
use Test::More;

use lib 'lib';

use Developer::Dashboard::Web::App;

my $repo_root = File::Spec->catdir( $Bin, '..' );

sub rail_purposes {
    my ($source) = @_;
    my ( $states, $first, $bodies ) =
      Developer::Dashboard::Web::App::_editor_section_states($source);
    my $rail =
      Developer::Dashboard::Web::App::_editor_rail_html( $states, $first, $bodies );
    my %purpose;
    while ( $rail =~ /<span class="editor-rail-name">(\w+)<\/span>.*?<span class="editor-rail-purpose">(.*?)<\/span>/gs ) {
        $purpose{$1} = $2;
    }
    return \%purpose;
}

# Part A: the two named missing cases.
{
    my $no_title = rail_purposes("STASH:\nkey = value\n:-----:\nHTML:\n<p>x</p>\n");
    is( $no_title->{TITLE}, 'The title of the page.',
        'missing TITLE serves its ruled purpose line' );

    my $no_stash = rail_purposes("TITLE: My Page\n:-----:\nHTML:\n<p>x</p>\n");
    is( $no_stash->{STASH}, 'Data the page keeps for its code to read.',
        'missing STASH serves its ruled purpose line' );
}

# Part B: the standing guards - present lines and every other
# missing line byte-for-byte as at master.
{
    my $purpose = rail_purposes("TITLE: My Page\n:-----:\nHTML:\n<p>x</p>\n");
    is( $purpose->{TITLE}, 'Already on this page: My Page',
        'guard: present TITLE still quotes its first line' );
    is( $purpose->{ICON}, 'An icon for the page - click to add it, Tab never creates it',
        'guard: missing ICON line at the issue 687 click wording' );
    is( $purpose->{HEAD},
        'Browser and search settings - click to add it, Tab never creates it',
        'guard: missing HEAD line unchanged' );
    is( $purpose->{BOOKMARK}, 'The name this page is saved under.',
        'guard: missing BOOKMARK line at the issue 807 wording' );
    is( $purpose->{NOTE}, 'A note kept with the page.',
        'guard: missing NOTE line unchanged' );

    my $with_code = rail_purposes("TITLE: My Page\n:-----:\nCODE1:\n1;\n");
    is( $with_code->{CODE1}, 'Already on this page',
        'guard: present CODE1 line unchanged' );
    my $no_code = rail_purposes("TITLE: My Page\n");
    is( $no_code->{CODE1}, 'First code block, then CODE2, CODE3, CODE4 upward',
        'guard: missing CODE1 line unchanged' );
    is( $no_code->{HTML}, 'The visible page content.',
        'guard: missing HTML line as ruled on issue 372' );

    my $empty_stash = rail_purposes("TITLE: My Page\n:-----:\nSTASH:\n");
    is( $empty_stash->{STASH}, 'Already on this page, empty',
        'guard: present and empty STASH line unchanged' );
}

# Part C: the conformance spec pair carries the two
# missing-state lines, so the spec matches the served rail.
{
    my $md_path = File::Spec->catfile( $repo_root, 'design', 'issue349',
        'spec-issue349-editor-workspace.md' );
    my $json_path = File::Spec->catfile( $repo_root, 'design', 'issue349',
        'spec-issue349-editor-workspace.json' );
    open my $mfh, '<', $md_path or die "read $md_path: $!";
    my $md = do { local $/; <$mfh> };
    close $mfh;
    open my $jfh, '<', $json_path or die "read $json_path: $!";
    my $json_text = do { local $/; <$jfh> };
    close $jfh;
    my $spec = JSON::XS->new->decode($json_text);
    my $rail_json = JSON::XS->new->canonical->encode(
        $spec->{regions}{left_rail} || {} );

    like( $rail_json, qr/\QThe title of the page.\E/,
        'spec: the JSON entry table carries the TITLE missing-state line' );
    like( $rail_json, qr/\QData the page keeps for its code to read.\E/,
        'spec: the JSON entry table carries the STASH missing-state line' );
    # The markdown assertions read the entry table's own
    # rows, not the whole document: the spec's dated update
    # note carries both wordings in prose, so a document-wide
    # presence check would pass on the note alone with the
    # rows gone (the hostile read's finding, 16 Dec 2026).
    like( $md, qr/^\| 1 \| TITLE \| missing \| \QThe title of the page.\E \|$/m,
        'spec: the markdown entry table carries the TITLE missing-state line' );
    like( $md, qr/^\| 6 \| STASH \| missing \| \QData the page keeps for its code to read.\E \|$/m,
        'spec: the markdown entry table carries the STASH missing-state line' );
}

done_testing();

__END__

=head1 NAME

t/1142-issue403-rail-missing-purpose.t - pins for the purpose lines of the missing TITLE and STASH rail entries

=head1 PURPOSE

Pin that a missing TITLE section and a missing STASH section
each serve a purpose line in the editor rail - "The title of
the page." and "Data the page keeps for its code to read." -
instead of the bare state line, that the conformance spec
pair carries the same two lines for the missing states, and
that every present line and every other missing line stands
unchanged.

=head1 WHY IT EXISTS

The rail's line table named purpose lines for six missing
sections, but TITLE and STASH fell through to the bare state
line, so the two entries taught nothing about what the
sections are for where every other missing entry teaches it.
The gap was reachable on any saved page whose source lacks
those blocks. Without a pin, a later change to the line
table could return either entry to the bare line, or drift
the served lines and the conformance spec apart, with no
test naming it.

=head1 WHEN TO USE

Run this file when the rail line table, the section model or
the editor workspace conformance spec changes.

=head1 HOW TO USE

Run it with prove from the repository root, with the built
library on the include path:

  prove -Ilib -Iblib/lib -Iblib/arch t/1142-issue403-rail-missing-purpose.t

The rail parts call the section state reader and the rail
renderer directly on raw page sources and compare the served
purpose spans; the spec parts read the conformance spec pair
from the repository and check the two missing-state lines
stand in the rail's entry table.

=head1 WHAT USES IT

The prove suite runs this file with the rest of t/. The
issue 403 verification cites its results beside the
neighbouring rail purpose suites.

=head1 EXAMPLES

A line table that returns the bare state line for a missing
TITLE or STASH fails the two named pins; a spec update that
lands in only one of the pair fails the other file's spec
pins; a change to any present line or to another section's
missing line fails the standing guards.

=cut
