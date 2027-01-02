use strict;
use warnings;

# Issue 598: a missing HEAD is the only clickable section-list
# entry and must say and look so (Ada pass 22 after mock, Ryan
# ruling 18 Dec 2026: click wording, cursor pointer, HEAD name
# underlined); and CODE gaps below the highest present number
# carry their own missing entry and purpose line, in the rail
# and in the guide summary alike. Large gaps are bounded by
# Ryan's ruling: up to ten missing code blocks listed
# individually; beyond ten, one collapsed entry naming the
# range (CODE2-CODE98) with the count in its purpose line
# ("97 code blocks, in number order."), and the summary gives
# the count and range, never every name. The ten is the total
# missing below the highest, CODE1 excluded, never the size of
# one run: beyond ten in total each contiguous run collapses
# to one range entry, a singleton run stays single, and the
# summary gives the total count with the runs. Ryan ruling
# 18 Dec 2026, named maximum: CODE9999 is the highest code
# block the editor lists. A number above 9999 is not a CODE
# entry and makes no gap, however it is spelled; the other
# sections stand exactly as if it were absent.

use Cwd qw(getcwd);
use File::Temp qw(tempdir);
use Test::More;
use Time::HiRes ();
use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

my $APP = 'Developer::Dashboard::Web::App';

sub states {
    my (%over) = @_;
    my %s = map { $_ => 'present' } qw(TITLE ICON HEAD BOOKMARK NOTE STASH HTML CODE1);
    for my $k ( keys %over ) {
        if ( defined $over{$k} ) { $s{$k} = $over{$k} }
        else                     { delete $s{$k} }
    }
    return \%s;
}

sub rail  { $APP->can('_editor_rail_html')->( $_[0], undef, {} ) }
sub guide { $APP->can('_editor_guide_html')->( $_[0] ) }
sub intro { $APP->can('_editor_intro_html')->( $_[0] ) }

sub entries {
    my ($html) = @_;
    my @out;
    while ( $html =~ /<a class="(editor-rail-entry[^"]*)"([^>]*)>(.*?)<\/a>/gs ) {
        my ( $class, $attrs, $inner ) = ( $1, $2, $3 );
        my ($name)    = $inner =~ /editor-rail-name">([^<]+)</;
        my ($state)   = $inner =~ /editor-rail-state">([^<]+)</;
        my ($purpose) = $inner =~ /editor-rail-purpose">([^<]*)</;
        push @out, { class => $class, attrs => $attrs, name => $name,
                     state => $state, purpose => $purpose };
    }
    return @out;
}
sub by_name { my ( $html, $n ) = @_; my ($e) = grep { ( $_->{name} // '' ) eq $n } entries($html); return $e || {} }
sub names   { map { $_->{name} } entries( $_[0] ) }

# --- HEAD missing: wording and affordance ---
{
    my $r = rail( states( HEAD => 'missing' ) );
    my $h = by_name( $r, 'HEAD' );
    ok( $h->{name}, 'HEAD missing: entry stands' );
    is( $h && $h->{purpose},
        'Browser and search settings - click to add it, Tab never creates it',
        'HEAD missing: Ada click wording exact' );
    ok( index( $r, 'add it here' ) < 0, 'HEAD missing: old wording gone' );
    like( $h ? $h->{attrs} : '', qr/ddAddSection\('HEAD'\)/, 'HEAD missing: click behaviour stands' );
    like( $h ? $h->{class} : '', qr/\beditor-rail-add\b/,
        'HEAD missing: entry carries the add affordance class' );
    my @clickable = grep { $_->{attrs} =~ /onclick|href/ } entries($r);
    is( scalar @clickable, 1, 'HEAD missing: no other entry is clickable' );
    my @add = grep { $_->{class} =~ /\beditor-rail-add\b/ } entries($r);
    is( scalar @add, 1, 'HEAD missing: affordance class on HEAD alone' );
}

# CSS, from a real served editor page (the t/1187 staging), so
# the affordance is judged where a browser meets it.
{
    my $home = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $home;
    # The neighbouring editor fixtures' hygiene, both halves
    # (CodeRabbit on PR 606): an inherited SSL-proxy marker
    # makes this plain loopback request read as a proxied
    # backend one, and the checkout this file runs from is a
    # runtime layer of its own, so a saved page there stands
    # in the lookup path. Clear the marker, and serve from
    # inside the temporary home, as t/1187 does.
    delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
    delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
    delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
    my $cwd = getcwd();
    chdir $home or die "Unable to chdir to $home: $!";
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $store = Developer::Dashboard::PageStore->new( paths => $paths );
    my $app   = Developer::Dashboard::Web::App->new(
        auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
        config   => Developer::Dashboard::Config->new( files => $files, paths => $paths ),
        pages    => $store,
        sessions => Developer::Dashboard::SessionStore->new( paths => $paths ) );
    my $get = sub {
        my ($path) = @_;
        my $res  = $app->handle( path => $path, remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
        my $html = $res->[2];
        if ( ref $html eq 'HASH' && ref $html->{stream} eq 'CODE' ) {
            my $out = ''; $html->{stream}->( sub { $out .= $_[0] if defined $_[0] } ); $html = $out;
        }
        return ( $res->[0], $html // '' );
    };
    my ( $status, $html ) = $get->('/');
    is( $status, 200, 'fresh editor serves' );
    like( $html, qr/\.editor-rail-add\s*\{[^}]*cursor:\s*pointer/s,
        'CSS: the add entry carries cursor pointer' );
    like( $html, qr/\.editor-rail-add\s+\.editor-rail-name\s*\{[^}]*text-decoration:\s*underline/s,
        'CSS: the add entry name is underlined' );
    unlike( $html, qr/\.editor-rail-entry\s*\{[^}]*cursor:\s*pointer/s,
        'CSS: plain entries gain no pointer' );

    # CodeRabbit on PR 606: the centre placeholder must read
    # the same CODE1 identity as the rail and guide. A page
    # carrying CODE01 and no CODE1 has its first code block,
    # so the rail states CODE1 present; the centre must not
    # still offer a missing CODE1 placeholder beside it.
    # Judged on the served page, so the canonical identity
    # may be shared at any seam. The control page with no
    # code block at all keeps its placeholder, so a fix that
    # simply drops the placeholder reds here.
    for my $case (
        [ code01page => [ { id => 'CODE01', body => 'print 1' } ] ],
        [ nocodepage => [] ],
      )
    {
        $store->save_page( Developer::Dashboard::PageDocument->new(
            id          => $case->[0],
            title       => 'Placeholder Page',
            description => 'A note body',
            layout      => { body => '<p>body</p>' },
            state       => { project => 'demo' },
            meta        => { codes => $case->[1] },
        ) );
    }
    my ( $s01, $h01 ) = $get->('/app/code01page/edit');
    is( $s01, 200, 'CODE01 page: its editor serves' );
    ok( index( $h01, 'CODE01' ) >= 0,
        'CODE01 page premise: the saved spelling reaches the editor' );
    is( by_name( $h01, 'CODE1' )->{state}, 'present',
        'CODE01 page premise: the rail states CODE1 present' );
    ok( index( $h01,
            '<section class="editor-block editor-block-missing" data-section="CODE1">' ) < 0,
        'CODE01 page: no missing CODE1 placeholder contradicts the rail' );
    my ( $snone, $hnone ) = $get->('/app/nocodepage/edit');
    is( $snone, 200, 'no-code page: its editor serves' );
    ok( index( $hnone,
            '<section class="editor-block editor-block-missing" data-section="CODE1">' ) >= 0,
        'no-code page: the missing CODE1 placeholder stands' );
    chdir $cwd or die "Unable to chdir back to $cwd: $!";
}

# --- HEAD present and empty: unchanged controls ---
{
    my $h = by_name( rail( states() ), 'HEAD' );
    is( $h->{purpose}, 'Already on this page', 'HEAD present: line unchanged' );
    is( $h->{attrs}, '', 'HEAD present: not clickable' );
    unlike( $h->{class}, qr/editor-rail-add/, 'HEAD present: no affordance class' );
    my $e = by_name( rail( states( HEAD => 'present and empty' ) ), 'HEAD' );
    is( $e->{purpose}, 'Already on this page, empty', 'HEAD empty: line unchanged' );
    is( $e->{attrs}, '', 'HEAD empty: not clickable' );
}

# --- CODE1 and CODE3: CODE2 missing, in order, both surfaces ---
{
    my $s = states( ICON => 'missing', HEAD => 'missing', CODE3 => 'present' );
    my $r = rail($s);
    my @n = names($r);
    my ($i1) = grep { $n[$_] eq 'CODE1' } 0 .. $#n;
    is_deeply( [ @n[ $i1 .. $#n ] ], [qw(CODE1 CODE2 CODE3)],
        'CODE1+CODE3: CODE2 stands between them in emit order' );
    my $g = by_name( $r, 'CODE2' );
    is( $g && $g->{state}, 'missing', 'CODE2 gap: state missing' );
    is( $g && $g->{purpose}, 'A code block, in number order.',
        'CODE2 gap: Ada purpose line' );
    ok( index( guide($s), 'ICON, HEAD and CODE2 are not created yet.' ) >= 0,
        'guide summary names the CODE2 gap' );
}

# --- Edge cells ---
{
    my $r = rail( states( CODE1 => undef, CODE3 => 'present' ) );
    my @n = names($r);
    is_deeply( [ grep { /^CODE/ } @n ], [qw(CODE1 CODE2 CODE3)],
        'CODE3 alone: CODE1 and CODE2 missing below it' );
    is( by_name( $r, 'CODE2' )->{purpose}, 'A code block, in number order.',
        'CODE3 alone: gap purpose stands' );

    my $m = rail( states( CODE3 => 'present', CODE6 => 'present' ) );
    is_deeply( [ grep { /^CODE/ } names($m) ],
        [qw(CODE1 CODE2 CODE3 CODE4 CODE5 CODE6)],
        'multiple gaps: every number to the highest, none above' );
    is( by_name( $m, 'CODE5' )->{state}, 'missing', 'multiple gaps: CODE5 missing' );

    my $none = rail( states( CODE1 => 'missing' ) );
    is_deeply( [ grep { /^CODE/ } names($none) ], ['CODE1'],
        'no CODE at all: CODE1 alone, nothing invented' );

    my $c = rail( states( CODE2 => 'present', CODE3 => 'present' ) );
    is_deeply( [ grep { /^CODE/ } names($c) ], [qw(CODE1 CODE2 CODE3)],
        'contiguous: unchanged' );
    is( by_name( $c, 'CODE2' )->{purpose}, 'Already on this page',
        'contiguous: present line unchanged' );
    ok( index( guide( states( CODE2 => 'present', CODE3 => 'present' ) ),
            'every section is on this page.' ) >= 0,
        'contiguous full page: summary unchanged' );
}

# --- The bound: ten individual, beyond ten collapsed ---
{
    my $ten = rail( states( CODE12 => 'present' ) );
    is_deeply( [ grep { /^CODE/ } names($ten) ],
        [ 'CODE1', ( map { "CODE$_" } 2 .. 11 ), 'CODE12' ],
        'exactly ten gaps: listed individually' );

    my $eleven = rail( states( CODE13 => 'present' ) );
    is_deeply( [ grep { /^CODE/ } names($eleven) ],
        [qw(CODE1 CODE2-CODE12 CODE13)],
        'eleven gaps: one collapsed range entry' );
    my $e = by_name( $eleven, 'CODE2-CODE12' );
    is( $e && $e->{state}, 'missing', 'collapsed: state missing' );
    is( $e && $e->{purpose}, '11 code blocks, in number order.',
        'collapsed: count in the purpose line' );

    my $s99 = states( CODE1 => undef, CODE99 => 'present' );
    my $r99 = rail($s99);
    is_deeply( [ grep { /^CODE/ } names($r99) ],
        [qw(CODE1 CODE2-CODE98 CODE99)],
        'CODE99 alone: bounded rail, range named' );
    is( by_name( $r99, 'CODE2-CODE98' )->{purpose},
        '97 code blocks, in number order.', 'CODE99: count exact' );
    my $g99 = guide($s99);
    ok( index( $g99, '97 code blocks (CODE2-CODE98)' ) >= 0,
        'CODE99 summary: count and range' );
    ok( index( $g99, 'CODE50' ) < 0, 'CODE99 summary: never every name' );
    ok( index( $r99, 'CODE100' ) < 0, 'nothing invented above the highest' );
    unlike( $g99, qr/code blocks \(CODE2-CODE98\) is not/, 'collapsed summary: the verb agrees' );
}

# --- The bound is the total missing, never one run ---
# Present blocks inside the span split the gaps into runs, and a
# per-run bound would let any number of small runs list without
# limit. The total below the highest, CODE1 excluded, decides:
# ten or fewer individual; beyond ten each run collapses, a
# singleton stays single, and the summary gives the total count
# with the runs, never every name. Interior names (CODE10,
# CODE9) judge the summary, since the guide's Tab sequence
# always carries CODE1 and CODE2.
{
    my $s = states( CODE7 => 'present', CODE20 => 'present' );
    my $r = rail($s);
    is_deeply( [ grep { /^CODE/ } names($r) ],
        [qw(CODE1 CODE2-CODE6 CODE7 CODE8-CODE19 CODE20)],
        'seventeen in two runs: both collapsed, present blocks in order' );
    is( by_name( $r, 'CODE2-CODE6' )->{state}, 'missing',
        'seventeen: first run state missing' );
    is( by_name( $r, 'CODE2-CODE6' )->{purpose},
        '5 code blocks, in number order.', 'seventeen: first run count' );
    is( by_name( $r, 'CODE8-CODE19' )->{purpose},
        '12 code blocks, in number order.', 'seventeen: second run count' );
    my $g = guide($s);
    ok( index( $g, '17 code blocks (CODE2-CODE6, CODE8-CODE19)' ) >= 0,
        'seventeen summary: total count with the runs' );
    ok( index( $g, 'CODE10' ) < 0, 'seventeen summary: never every name' );

    my $s10 = states( CODE6 => 'present', CODE13 => 'present' );
    my $r10 = rail($s10);
    is_deeply( [ grep { /^CODE/ } names($r10) ],
        [ map { "CODE$_" } 1 .. 13 ],
        'exactly ten in two runs: listed individually' );
    is( by_name( $r10, 'CODE12' )->{purpose}, 'A code block, in number order.',
        'exactly ten in two runs: gap purpose stands' );
    ok( index( guide($s10), 'CODE5' ) >= 0,
        'exactly ten in two runs: summary still names the gaps' );

    my $s11 = states( CODE3 => 'present', CODE14 => 'present' );
    my $r11 = rail($s11);
    is_deeply( [ grep { /^CODE/ } names($r11) ],
        [qw(CODE1 CODE2 CODE3 CODE4-CODE13 CODE14)],
        'eleven with a singleton: singleton single, other run collapsed' );
    is( by_name( $r11, 'CODE2' )->{purpose}, 'A code block, in number order.',
        'singleton run: the single purpose line, no range of one' );
    is( by_name( $r11, 'CODE4-CODE13' )->{purpose},
        '10 code blocks, in number order.', 'eleven: collapsed run count' );
    my $g11 = guide($s11);
    ok( index( $g11, '11 code blocks (CODE2, CODE4-CODE13)' ) >= 0,
        'eleven summary: total count with singleton and range' );
    ok( index( $g11, 'CODE9' ) < 0, 'eleven summary: never every name' );
}

# --- Hugo L1 and the named maximum: CODE9999 ---
# _editor_code_gaps and the rail walked 2..highest, so one page
# carrying a huge CODE number would hold every editor render
# (probed 18 Dec 2026: about 1.8 seconds per million, rail and
# guide together, for a two-kilobyte rail). The arithmetic fix
# stands, and Ryan ruled 18 Dec 2026 a named maximum instead
# of exact integers at any size: CODE9999 is the highest code
# block listed. Above 9999 a number is not a CODE entry, makes
# no gap and is not counted, in rail or guide; no crash, no
# scientific notation, and every other section stands exactly
# as if it were absent. The five second bound stays: the
# looping shape needed tens of seconds for CODE19999999, the
# arithmetic and bounded shapes need milliseconds.
{
    my $s = states( CODE1 => undef, CODE9999 => 'present' );
    my $start = Time::HiRes::time();
    my $r = rail($s);
    my $g = guide($s);
    my $elapsed = Time::HiRes::time() - $start;
    is_deeply( [ grep { /^CODE/ } names($r) ],
        [qw(CODE1 CODE2-CODE9998 CODE9999)],
        'CODE9999 alone: the maximum, one collapsed range, exact' );
    is( by_name( $r, 'CODE9999' )->{state}, 'present',
        'CODE9999 alone: present' );
    is( by_name( $r, 'CODE2-CODE9998' )->{purpose},
        '9997 code blocks, in number order.', 'CODE9999: count exact' );
    ok( index( $g, '9997 code blocks (CODE2-CODE9998)' ) >= 0,
        'CODE9999 summary: count and range' );
    cmp_ok( $elapsed, '<', 5,
        'CODE9999: rail and guide render fast' )
      or diag "rail and guide took $elapsed seconds for CODE9999";

    my $z = rail( states( CODE1 => undef, CODE0009999 => 'present' ) );
    is_deeply( [ grep { /^CODE/ } names($z) ],
        [qw(CODE1 CODE2-CODE9998 CODE9999)],
        'CODE0009999: leading zeros still reach the maximum' );

    # Just above, alone and beside real blocks: absent in full.
    my $a = states( CODE1 => undef, CODE10000 => 'present' );
    my $ra = eval { rail($a) };
    ok( $ra && !$@, 'CODE10000: rail renders, no crash' );
    is_deeply( [ grep { /^CODE/ } names( $ra // '' ) ], [qw(CODE1)],
        'CODE10000 alone: no entry, no gap invented' );
    is_deeply( [ grep { !/^CODE/ } names( $ra // '' ) ],
        [qw(TITLE ICON HEAD BOOKMARK NOTE STASH HTML)],
        'CODE10000 alone: other sections intact' );
    my $ga = guide($a);
    ok( index( $ga, '7 blocks present' ) >= 0
          && index( $ga, 'CODE1 is not created yet.' ) >= 0,
        'CODE10000 summary: not counted, only CODE1 missing' );
    ok( index( ( $ra // '' ) . $ga, '10000' ) < 0,
        'CODE10000: the number stands nowhere' );

    my $m = states( CODE3 => 'present', CODE10000 => 'present' );
    my $rm = rail($m);
    is_deeply( [ grep { /^CODE/ } names($rm) ], [qw(CODE1 CODE2 CODE3)],
        'CODE10000 beside CODE3: real blocks and gap unchanged' );
    ok( index( guide($m), '9 blocks present' ) >= 0,
        'CODE10000 beside CODE3: guide counts real blocks only' );

    my $huge = states( CODE1 => undef, CODE19999999 => 'present' );
    my $hstart = Time::HiRes::time();
    my $rh = eval { rail($huge) };
    my $gh = eval { guide($huge) };
    my $helapsed = Time::HiRes::time() - $hstart;
    ok( $rh && $gh && !$@, 'huge CODE: rail and guide render, no crash' );
    is_deeply( [ grep { /^CODE/ } names( $rh // '' ) ], [qw(CODE1)],
        'huge CODE alone: above the maximum, no entry or gap' );
    ok( index( ( $rh // '' ) . ( $gh // '' ), '19999999' ) < 0,
        'huge CODE: the number stands nowhere' );
    cmp_ok( $helapsed, '<', 5,
        'huge CODE: rail and guide render by arithmetic, never by walking the span' )
      or diag "rail and guide took $helapsed seconds for CODE19999999";
}

# --- CodeRabbit: a leading zero is the same block ---
# Section names accept CODE\d+ (PageDocument), so a page can
# carry CODE03, or CODE03 beside CODE3. Probed 18 Dec 2026 at
# bf642aa: CODE03 alone rendered canonical CODE3 but missing,
# because the number was canonical and the state lookup was
# not; CODE03 beside CODE3 listed CODE3 twice and counted it
# twice in the guide. Contract: one entry per number, the
# canonical label (CODE3, never CODE03), the real state, and
# gaps counted once.
{
    my $s = states( CODE03 => 'present' );
    my $r = rail($s);
    is_deeply( [ grep { /^CODE/ } names($r) ], [qw(CODE1 CODE2 CODE3)],
        'CODE03 alone: one canonical CODE3 entry' );
    is( by_name( $r, 'CODE3' )->{state}, 'present',
        'CODE03 alone: present, never missing' );
    is( by_name( $r, 'CODE2' )->{state}, 'missing', 'CODE03 alone: CODE2 gap stands' );
    ok( index( guide($s), 'CODE2 is not created yet.' ) >= 0,
        'CODE03 summary: only the gap is missing' );

    my $e = rail( states( CODE03 => 'present and empty' ) );
    is( by_name( $e, 'CODE3' )->{state}, 'present and empty',
        'CODE03 empty: the empty state survives canonicalising' );

    my $d = states( CODE03 => 'present', CODE3 => 'present' );
    my $rd = rail($d);
    is_deeply( [ grep { /^CODE/ } names($rd) ], [qw(CODE1 CODE2 CODE3)],
        'CODE03 beside CODE3: no duplicate entry' );
    ok( index( guide($d), '9 blocks present' ) >= 0,
        'CODE03 beside CODE3: counted once in the guide' );

    my $d2 = rail( states( CODE02 => 'present', CODE2 => 'present' ) );
    is_deeply( [ grep { /^CODE/ } names($d2) ], [qw(CODE1 CODE2)],
        'CODE02 beside CODE2: no duplicate entry' );

    my $t = rail( states( CODE0003 => 'present', CODE03 => 'present', CODE3 => 'present' ) );
    is_deeply( [ grep { /^CODE/ } names($t) ], [qw(CODE1 CODE2 CODE3)],
        'three spellings of three: one entry' );

    my $sg = states( CODE03 => 'present', CODE20 => 'present' );
    my $rg = rail($sg);
    is_deeply( [ grep { /^CODE/ } names($rg) ],
        [qw(CODE1 CODE2 CODE3 CODE4-CODE19 CODE20)],
        'CODE03 with collapsed gaps: in order, once' );
    is( by_name( $rg, 'CODE3' )->{state}, 'present',
        'CODE03 with collapsed gaps: present' );
    my $gg = guide($sg);
    ok( index( $gg, '17 code blocks (CODE2, CODE4-CODE19) are not created yet.' ) >= 0
          && index( $gg, 'CODE3 and 17 code blocks' ) < 0,
        'CODE03 summary: gaps counted once, block not missing' );
}

# --- CodeRabbit: CODE01, CODE0, and numbers past the maximum ---
# Probed 18 Dec 2026 at 3d32afd: CODE01 already canonicalises to
# CODE1 once with its real state, and CODE0 or CODE00 invents no
# gap, duplicate or crash (it is simply not listed - CODE blocks
# run CODE1 upward). The fault is size: canonicalising with
# $1 + 0 turns CODE99999999999999999999 into CODE1e+20. Ryan's
# named maximum CODE9999 answers it without bigint: a number
# above 9999, twenty digits or leading zeros alike, is simply
# not listed or counted, and no scientific notation can reach
# the page.
{
    my $s = states( CODE1 => undef, CODE01 => 'present' );
    my $r = rail($s);
    is_deeply( [ grep { /^CODE/ } names($r) ], [qw(CODE1)],
        'CODE01 alone: one canonical CODE1 entry' );
    is( by_name( $r, 'CODE1' )->{state}, 'present',
        'CODE01 alone: present, never missing' );
    ok( index( guide($s), '8 blocks present' ) >= 0,
        'CODE01 summary: counted once, nothing missing' );
    my $e = rail( states( CODE1 => undef, CODE01 => 'present and empty' ) );
    is( by_name( $e, 'CODE1' )->{state}, 'present and empty',
        'CODE01 empty: the empty state survives' );
    my $d = rail( states( CODE01 => 'present', CODE3 => 'present' ) );
    is_deeply( [ grep { /^CODE/ } names($d) ], [qw(CODE1 CODE2 CODE3)],
        'CODE01 beside CODE1 and CODE3: no duplicate, gap stands' );

    for my $zero (qw(CODE0 CODE00)) {
        my $z = states( $zero => 'present', CODE3 => 'present' );
        my $rz = eval { rail($z) };
        ok( $rz && !$@, "$zero: rail renders, no crash" );
        is_deeply( [ grep { /^CODE/ } names( $rz // '' ) ],
            [qw(CODE1 CODE2 CODE3)],
            "$zero: no invented gap, duplicate or entry" );
        ok( index( guide($z), '9 blocks present' ) >= 0,
            "$zero summary: not counted" );
    }
    my $zz = rail( states( CODE0 => 'present', CODE00 => 'present' ) );
    is_deeply( [ grep { /^CODE/ } names($zz) ], [qw(CODE1)],
        'CODE0 beside CODE00: still nothing invented' );

    my $h = states( CODE1 => undef, CODE00019999999 => 'present' );
    is_deeply( [ grep { /^CODE/ } names( rail($h) ) ], [qw(CODE1)],
        'huge leading zero: above the maximum, not listed' );

    my $big = '99999999999999999999';
    my $bs = states( CODE1 => undef, "CODE$big" => 'present' );
    my $br = eval { rail($bs) };
    my $bg = eval { guide($bs) };
    ok( $br && $bg && !$@, 'twenty digits: rail and guide render, no crash' );
    is_deeply( [ grep { /^CODE/ } names( $br // '' ) ], [qw(CODE1)],
        'twenty digits: above the maximum, no entry or gap' );
    is_deeply( [ grep { !/^CODE/ } names( $br // '' ) ],
        [qw(TITLE ICON HEAD BOOKMARK NOTE STASH HTML)],
        'twenty digits: other sections intact' );
    ok( index( $bg // '', '7 blocks present' ) >= 0
          && index( $bg // '', 'CODE1 is not created yet.' ) >= 0,
        'twenty digits summary: not counted, only CODE1 missing' );
    ok( index( ( $br // '' ) . ( $bg // '' ), '1e+' ) < 0
          && index( ( $br // '' ) . ( $bg // '' ), $big ) < 0,
        'twenty digits: no scientific notation, number nowhere' );
}

# --- 611: the sentences stay true at the bounds ---
# Ryan ruled copy true, behaviour unchanged. The fresh intro makes
# no every-section claim; the existing intro and guide now name
# the listed-sections claim (issue 827) and the bounded purpose line (issue 836).
{
    my $intro_new = 'the section list carries the state of every section it lists, on the page or not.';
    my $guide_new = 'Every section named in the section list that is not on this page yet carries a purpose line there.';
    for my $case (
        [ 'collapsed', states( CODE20 => 'present' ) ],
        [ 'CODE9999',  states( CODE9999 => 'present' ) ],
        [ 'CODE10000', states( CODE10000 => 'present' ) ],
        [ 'existing',  states() ],
      )
    {
        my ( $label, $st ) = @$case;
        my $i = intro($st); my $g = guide($st);
        ok( index( $i, $intro_new ) >= 0, "$label intro: listed claim exact" );
        ok( index( $g, $guide_new ) >= 0, "$label guide: bounded purpose claim exact" );
        ok( index( $i, 'every section, on the page or not' ) < 0,
            "$label intro: old false claim absent" );
        ok( index( $g, 'its own purpose line' ) < 0,
            "$label guide: old own-line claim absent" );
    }
    my %fresh = ( TITLE => 'present', STASH => 'present and empty' );
    my $fi = intro( \%fresh );
    ok( index( $fi, 'Start a new page' ) >= 0, 'blank intro stands' );
    ok( index( $fi, 'every section' ) < 0, 'blank intro: no every-section claim' );
    ok( index( guide( \%fresh ), $guide_new ) >= 0, 'fresh guide: bounded purpose claim exact' );
}

done_testing();

__END__

=head1 NAME

t/1190-issue598-editor-rail-gaps.t - HEAD click visible, CODE gaps listed and bounded

=head1 PURPOSE

Pin Ada pass 22 HEAD wording and affordance, CODE gap entries in
rail and guide summary, and the ten-gap collapsed bound.

=head1 WHY IT EXISTS

A missing HEAD looked like every plain entry, and a missing CODE2
had no entry at all, against the 592 sentences.

=head1 WHEN TO USE

When changing the editor section list, guide summary or rail CSS.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1190-issue598-editor-rail-gaps.t

=head1 WHAT USES IT

The issue 598 TDD cycle.

=head1 EXAMPLES

CODE1 and CODE3 show CODE2 missing between them; CODE99 alone
shows one CODE2-CODE98 entry; CODE1, CODE7 and CODE20 show
CODE2-CODE6 and CODE8-CODE19, because the ten is the total
missing, never one run. CODE9999 is the named maximum and
renders one exact collapsed range; CODE10000 and anything
above is not listed or counted, and a huge number still
renders in well under five seconds, because the gaps are
arithmetic over the present numbers, never a walk to the
highest.

=cut
