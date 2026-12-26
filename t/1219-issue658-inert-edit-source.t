# Issue 658 pins: edit and source are inert, skill mode=source
# is honoured inertly, and render and Play still execute once.
#
# The ticket, whole, as read live on 19 Dec 2026 (no comments):
# AC1 counter +0 on all edit/source faces. AC2 hanging CODE
# editor opens bounded. AC3 skill mode=source shows source
# inert. AC4 render/Play still execute once. AC5 Hugo clean
# (a later scan, no cell here can stand for it). Ryan rulings
# carried into these pins: the ticket ACs govern scope;
# edit/source are inert, confirmed; skill mode=source is
# honoured inertly, never rendered; an unknown mode REFUSES,
# it does not fall through to an inert editor; skill
# mode=source under no-editor answers 403 exactly as the
# source route does, so the fix cannot open a disclosure face
# the read-only mode closed.
#
# Why the counter has four letters. On the mapped master
# every affected face calls prepare_page unconditionally
# before deciding what to show, and prepare_page has two
# execution surfaces, not one: the CODE blocks, plain
# in-process eval with no bound, and the templates, Template
# Toolkit with EVAL_PERL and eval helpers, so a PERL block in
# the HTML runs and can hang exactly as CODE does. Skipping
# CODE alone would leave the second surface executing on
# every editor open. So each fixture appends A from CODE1, B
# from CODE2 and T from a template PERL block to one counter
# file, E from the template eval helper beside them, and
# every cell judges the DELTA of all four letters,
# never an absolute count and never lines (a CRLF leg must
# not move the arithmetic). Inert means A0 B0 T0 E0; execute
# once means each letter exactly once, which also reds a
# double prepare. CODE prints a computed marker and the
# template prints another, neither spelled anywhere in the
# source, because an editor and a source view contain the
# CODE text itself: only a computed value can tell rendered
# from shown. Every cell asserts status and shape beside the
# delta, so a 403, a 404 or a blank 200 cannot pass an inert
# cell vacuously; the ruled refusals assert a 4xx, no editor
# and no computed output, the delta, and that the page still
# stands. POST cells assert the disk as well, so inert never
# means the typed instruction was dropped, and a skill POST
# asserts the skill file unchanged, so inert never means a
# read-only page was quietly written. Inert cells carry an
# ordinary request parameter where the face takes one, since
# the problem statement is parameterised execution, not
# execution in the abstract. Positive premises run first for
# each loader (saved, root instruction, token, skill), and a
# render runs again at the end, so a fixture that never
# executed at all cannot green the file.
#
# The mechanism is the developer's. A mode argument to
# prepare_page, a gate that prepares only for render, an
# inert loader at each face, or any shape with these outcomes
# passes; nothing here reads the source of the product. The
# first rounds pinned no refusal's exact status beyond 4xx
# and the two ruled 403s; the STRICT round below is the
# exception Ryan ruled, the standing mode contract's exact
# 400 Invalid mode, because that contract now stands in the
# delivered code to be read. One warning the cells enforce without
# naming it: a denylist of edit and source fails the unknown
# mode cells, and a CODE-only skip fails every T letter.
#
# Hanging cells run in a bounded child, never in this
# process: today the child outlives its 30 second bound and
# is killed with its whole process group, and the cell reds
# in words instead of hanging the suite. A healthy child
# premise runs first, so a child that cannot start at all is
# named as that, not read as a hanging page. No alarm (a
# Windows leg has none worth the name) and no direct process
# duplication (t/246): the house bounded runner stands.
#
# Test number 1219, assigned by Ryan on 19 Dec 2026: the
# number this file was first written under collided with
# issue 656, with 1217 taken by issue 632 and 1218 by issue
# 633, so it renumbered whole to 1219. Checked the same day
# across all 543 origin branches: no t/1219 stood anywhere.
#
# Base: mapped at b720b96dd, written on origin/master
# 0596095b6 after a fetch moved it; the move was documentation
# comments in three files, no behaviour, and every mapped
# face was re-probed live on the new base before a cell was
# written: each inert face below answered its shape with
# A1 B1 T1, each render A1 B1 T1 with both computed markers,
# autosave and the skill 409s A0 B0 T0, and the no-editor
# token unknown mode executed A1 B1 T1 before its 403.
#
# The red record (Maya's seventh ground), run whole on the
# unfixed base 19 Dec 2026, perl 5.40.5, prove -b: an exact
# plan of 391, 227 green, 164 red. The reds by ground: stray
# modes 60, AC1 inert faces 36, AC3 skill source and unknown
# modes 33, no-editor disclosure 16, AC2 hanging children 12
# (each killed at its 30 second bound), unknown-mode autosaves
# 4, final 3; 95 of the 164 are counter cells, the page
# executing where it must not, the rest are renders where
# source or a refusal stands, refusals that never came, disks
# a refused mode had already written, and the hangs. Every
# control green in the same run: all four render premises
# executing A, B, T and E exactly once, Play, the blur
# autosave and the render after it, both read-only 409s now
# held to the no-leak bar, every skill entry point rendering
# with no mode, and the no-editor renders.
#
# STRICT round (Ryan ruling, issue 658 comment 7869220622,
# 19 Dec 2026, on June's hostile evidence at 697f12340ceb):
# the delivered skill mode=edit editor on render routes, then
# an unpinned face below, is refused, because the editor
# carries a Play CODE execution path and no save cures it;
# and a contradicted or unknown mode through the internal
# bookmark forward, whose merge lets the body silently win,
# refuses before execution, skill destination only, the saved
# render route not silently changed. Exact status from the
# standing mode contract, read in the code: page_request_mode
# (Codec) flags unknown and contradicted modes bad and both
# dispatch faces answer 400, plain Invalid mode and nothing
# beside it, so edit on a route that does not accept it pins
# that exact answer, never an invented one. Ordering under
# no-editor, judged the same way: on a render route the mode
# judgement stands before the no-editor 403, which answers a
# mode the route accepted (source), so edit there pins 400
# under no-editor too - today it answers 403, and that change
# is named here in the open for Ryan, not buried. The named
# editor keeps 403, source keeps 403. Red record, run whole
# at 697f12340ceb plus these pins, perl 5.40.5, prove -b
# after make: plan 499, 440 green, 59 red, every red a new
# STRICT cell and all 391 standing tests green. By ground:
# mode=edit on render routes 30 (15 cells, status and shape,
# 200 editor handed out, counter +0 - inert, but carrying
# Play), the forward collapse 20 (query edit, source and
# unknown over body render each executing A B T E once, the
# instruction cell the same, render over edit or source and
# the renderless pairs disclosing; render over unknown and a
# lone unknown already 400 and green), no-editor 9 (edit 403
# where 400 pins, and the forward contradiction executing).
# Controls green in the same run: render once first, forward
# agreement on source and on render, the named editor, its
# designed Play once, mode=source inert, every disk unchanged.
#
# Amara round (her pin attack at 291004f42caad, Ryan rulings
# 19 Dec 2026). Five grounds closed in cells, every as-today
# control probed live at that head before it was written.
# (1) AC2 premises load-bearing: the hang needles, loop text,
# counter and section, stand in the shape judged, and a bounded
# render of each very fixture appends H once and is killed at
# 15 seconds, so a dropped section or a syntax error reds by
# name. (2) The saved render route as today, not a limit in
# prose: direct edit, source, unknown, differing duplicates,
# POST, dd_render, and a bookmark forward in each spelling,
# contradiction and the bookmark's own query included, render
# once, under no-editor too, so a top-of-dispatch fix that
# changes saved behaviour reds. (3) No-editor ordering whole:
# accepted 403, invalid, contradicted, unknown and differing
# duplicates 400 Invalid mode first, the read-only skill 409s are
# editor-enabled only, no-editor answering 403 (Ryan ruling,
# 19 Dec 2026), POST faces and byte-unchanged disks
# included. (4) The real skill dd_play marked POST: typed
# render once, edit and autosave 409 not 400, contradiction,
# duplicates, the bookmarks query face, no-editor ordering.
# (5) Differing duplicate mode values are a contradiction, 400,
# nothing executes or saves; identical duplicates are the
# accepted mode; case and whitespace on the strict faces beside
# them. Cheap harness with them: headers under the no-leak bar,
# disk byte equality, stray refusals never 401, 404 or 409, the
# editor Play URL proved before the dd_render navigation, and
# the any-method and every-entry-point claims trued to the named
# faces actually staged. One conflict named in the open: today
# every instruction POST answers no-editor before the mode or
# the read-only page, so the ruled 400-first cells answer
# 403 today; the ruled contract is pinned, not today's ordering.
# Red record, run whole at 291004f42caad plus these pins, perl
# 5.40.5, prove -b after make: plan 758, 646 green, 112 red.
# The 59 STRICT reds stand, and 53 reds are this round: dd_play
# differing duplicates executing 3, duplicates on token, skill,
# forward and root 28 (the root instruction stored on disk
# beside them), no-editor edit through dd_render and bookmarks
# 4, no-editor differing duplicates executing 6, invalid
# instruction POSTs answering 403 where 400 pins 8, dd_play contradicted and unknown under
# no-editor 4. Every other new cell green in the same run: the
# three hang render premises killed at their bound with H once,
# every saved as-today control, dd_play typed Play once with its
# 409s, identical duplicates, case and whitespace 400s, accepted
# no-editor 403s, and every disk byte for byte.
#
# Hostile round (June's hostile read at 571d9c3f8, 19 Dec
# 2026, Faults 1 and 2). Fault 1, the duplicate mode array
# leak: the one parser keeps duplicate mode keys whole for the
# judgement and prepare and the forward collapse them, but
# Ajax, designed execution outside any mode judgement, was
# never collapsed, so a handler reached with mode=one&mode=two
# read QUERY_STRING mode=ARRAY(0x...), a params JSON array
# and an array in params() where the last-wins string stood
# before this issue. Pinned as today, like the saved render:
# a real saved handler, a real skill handler with its own
# marker, and the transient token code block execute and hand
# the handler the last value a string in QUERY_STRING, the
# params JSON and params(), differing and identical
# duplicates, POST query and POST body, the /ajax/<file> route
# included, the values one and two so a fix that judges Ajax
# modes at all reds. Fault 2, the paper, negative pins only:
# three false universal sentences in docs/wiki/HTTP-API.md
# must not stand verbatim, no replacement wording pinned.
# Red record, run whole twice identical at 571d9c3f8 plus
# these pins, perl 5.40.5, prove -b after make: plan 818,
# 792 green, 26 red, every red a new cell and all 758 standing
# tests green. By ground: saved Ajax 15 (differing, identical,
# POST query, POST body and the file route, QUERY_STRING, JSON
# and params() each), skill Ajax 6, the transient token block
# 2, the paper 3. Controls green in the same run: a single
# mode, duplicate x last-wins, a query and body mode that
# disagree with the body winning, and every handler marker,
# so each red is the array itself and never a handler that
# failed to run. Lena pin-attack correction (19 Dec 2026):
# recognised Ajax modes pinned beside one and two (differing
# mode=edit and mode=render executes last-wins, a single
# mode=edit executes), and QUERY_STRING judged exactly once,
# so an array expanded to repeated pairs reds beside collapsed
# params. Red record, run whole at 785fe4aa2 plus these pins:
# plan 828, 799 green, 29 red - the 26 standing reds plus the
# recognised-duplicates QUERY_STRING, JSON and params() cells;
# the single mode=edit cell green whole, every control and
# handler marker green.
#
# 651 seam round (master a93b6612b0f8, Ryan ruling 19 Dec
# 2026, pins before composition). 651 merged direct Play 303
# landings and the refused editor standing in the three mode
# seats this branch also rewrote. A: the judged mode, never a
# raw read, governs both redirects and the skill edit, so
# identical duplicates, an array raw, and a query and body
# that agree land and stand exactly as a single mode. B: root
# saved Play trued in place, 303 exact Location, counter +0
# on the POST, the landing GET +1 exactly once. C: Ryan ruled
# 651 wins an explicit skill edit, the editor standing typed
# whole at 409 with the read-only words, counter +0 and the
# disk unchanged, the no-mode edit default merged 651 answers
# the same way beside it; 658 no-leak stands for the autosave
# plain 409 and every 400. D: rename Play 303 then +1, marked
# and unmarked, duplicates and agreement, contradicted,
# unknown and differing duplicates 400 first with nothing
# saved, a rename Save in place inert, the old page whole.
# Red record, run whole at 28b5c1a33ec9 plus these pins, 651
# code absent on the branch, perl 5.40.5, prove -b after make:
# plan 894, 868 green, 26 red, every red a seam cell and all
# 828 standing tests green in their trued shapes beside them.
# The 26: seven direct Play POSTs (root single, body and query
# identical duplicates and agreement; rename marked, duplicates
# and agreement) each rendering in place at 200 and executing
# where 303 and +0 pin, three reds each; and five skill edit
# shapes answering the plain 409 where the editor standing
# typed whole pins. Controls green in the same run: every
# landing GET rendering once, every disk byte for byte, the
# autosave plain no-leak 409s, the rename 400s storing nothing,
# and the rename Save. These reds are the composition's to
# clear, never a claim the branch alone is faulty.
#
# 672 seam round (master 737fb356bffe, 20 Dec 2026, pins on
# the merged tree before recomposition). 672 put the root
# no-BOOKMARK seat - autosave 403 JSON, form refused editor,
# cannot-save guide - in the root_response this branch taught
# to judge the mode first, and no suite crossed them: the root
# bad-mode cells above all carry a BOOKMARK, t/1223 and t/1222
# are HTML with no CODE, t/1191 unnamed carries no bad mode or
# counter. One counter fixture with no BOOKMARK, tokens
# disabled, the same text with a BOOKMARK rendering +1 first:
# an accepted autosave is the 403 JSON exact at +0 with the
# disk byte for byte; unknown, contradicted and differing
# duplicate autosaves and a form bad mode are 400 Invalid mode
# plain and no-leak, never the JSON or the editor standing;
# form Play and Save stand in the refused editor typed whole
# with the cannot-save guide at +0; under no-editor the accepted
# autosave is the no-editor 403, never the JSON, and a bad mode
# is still 400 first; tokens allowed beside them, the 409 JSON
# at +0 and Play rendering +1. Record, run whole on the local
# merged tree b48577a8e056 (this branch 5b456955a121 plus master
# 737fb356bffe, merge clean), perl 5.40.5, prove -b after make:
# plan 937, all green, the ordering correct as merged, so these
# pins guard the seam and name no product fix. Not vacuous, two
# scratch mutants run whole and reverted whole: the bad-mode
# return moved below the no-id seat red 14 - the three seam
# autosave bad spellings, the form bad mode and the no-editor
# bad mode, status and shape each, beside the four standing
# no-editor root cells that move with it; a prepare_page inside
# the refused editor red 7 - both seam Play and Save counters,
# beside the five skill editor-standing counters. No mutant
# stands in any delivered tree.
#
# Named limits and unpinned faces, by the ACs-govern ruling,
# not widened silently. A ruling is owed if any of these is
# wanted in scope:
# - An empty duplicate beside a mode, mode= next to
#   mode=render: empty names no mode in the standing contract
#   and no ruling says whether it contradicts one, so no cell
#   prejudges it. A marked dd_play POST naming a bookmark
#   forward id itself is likewise unpinned: the editor Play URL
#   is the page id, proved in the cells, never a forward.
# - Skill and saved raw URL bookmarks (no CODE of their own to
#   execute), provider pages, a skill index route, and custom
#   skill app routes
#   (they converge on the same dispatcher response the four
#   named skill entry points and the internal bookmark
#   forward exercise, but no cell here stages a custom route
#   table, so that convergence is a mapping claim, not a
#   proven one).
# - Stray modes are pinned, not a limit any more (Maya's
#   pin-attack ground, relayed by Ryan 19 Dec 2026): a named
#   edit or source route carrying render, an unknown mode, a
#   case or whitespace variant, an empty or duplicated mode,
#   or query and body modes that disagree executes nothing,
#   whatever the spelling, and answers either a 4xx refusal
#   that leaks no source or the route's own inert shape -
#   the status is unruled, so neither honest reading is
#   prejudged, and any 5xx, rendered marker or counter move
#   reds. What stays unpinned inside that: an instruction
#   POST whose one mode is render is Play under AC4, never a
#   stray, so no cell asks it to be inert; only a disagreement
#   beside it is pinned. On the token and root faces, where
#   the mode is the route selector itself, a case or
#   whitespace variant of render is an unknown mode and
#   refuses under the standing ruling, and a query and body
#   disagreement executes nothing.
# - The action route and nav fragments; Ajax is pinned above,
#   not a limit any more. The ticket's possible solution keeps
#   action and Ajax executing as designed, and the action
#   route's prepared state is load-bearing. Action params,
#   investigated for the hostile round and not stageable
#   honestly: this harness configures no action runner, and
#   the real runner never reads the request params at all -
#   its builtins answer the page and the paths, its command
#   kind takes the action's own command, cwd and env - so the
#   duplicate mode array standing in the params handed to the
#   action response has no observable face today, and a
#   capturing fake runner would pin an internal interface, not
#   a behaviour. What Stefan must audit and collapse to the
#   last-wins string all the same, so no future runner inherits
#   the array: the saved page action, the transient POST
#   /action and the encoded atoken action, and every other
#   consumer of the one parser outside a mode judgement.
#   Fixtures keep the counter out of
#   nav: no nav page stands in either home, so a render delta
#   of one is the page itself, and nav preparation on render
#   is neither pinned nor blamed.
# - Blank and missing page editors (no page, no counter, a
#   cell would be vacuous), the command line source and show
#   faces (parse-only today on the mapping, no cell here),
#   no-editor token mode=edit (forced to render today, the
#   standing read-only behaviour, not named by an AC), and
#   the requirement that no environment privilege changes
#   (no AC names a cell for it; that is Hugo's AC5 ground).
# - The wire. Cells drive the real app handle() with loopback
#   and a host header, the standing server shape; a socket,
#   a browser and the Dancer2 dispatch are not proven here,
#   and Windows and Mac are not claimed until their legs run
#   this file. The child bound is 30 seconds, so a leg slower
#   than that at plain startup reds the healthy premise by
#   name rather than passing a hang cell.

use strict;
use warnings;

use Config ();
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::XS ();
# An exact plan, never done_testing: a dropped loop or a
# shrunk matrix reds as a count, it does not shrink silently.
use Test::More tests => 948;
use URI::Escape qw(uri_escape);

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";
use lib File::Spec->catdir( $Bin, 'lib' );

BEGIN {
    # A clean room before any product module reads the
    # environment: every DEVELOPER_DASHBOARD_ variable the
    # leg happens to carry goes, then the one this file needs
    # stands by name. Transient tokens are default-deny, and
    # the token loader is one of the faces under pin.
    delete @ENV{ grep { /\A(?:DEVELOPER_DASHBOARD_|DD_TEST_)/ } keys %ENV };
    $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
}

use Developer::Dashboard::Auth;
use Developer::Dashboard::Codec qw(encode_payload);
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
use Local::BoundedCommand qw(run_bounded);

my $sep = ':' . ( '-' x 80 ) . ':';

# One fresh home with the real app over it, the t/1191 harness
# shape. Two homes stand in this file: the main one, and a
# separate one for the hanging pages, so a hanging fixture can
# never be what a later render of a healthy page trips over.
sub _make_home {
    my $home = tempdir( CLEANUP => 1 );
    my $paths   = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files   = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $store   = Developer::Dashboard::PageStore->new( paths => $paths );
    my $config  = Developer::Dashboard::Config->new( files => $files, paths => $paths );
    my $app     = Developer::Dashboard::Web::App->new(
        auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
        config   => $config,
        pages    => $store,
        sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
    );
    return { home => $home, app => $app, store => $store, config => $config };
}

my $main = _make_home();
$ENV{HOME}        = $main->{home};
$ENV{USERPROFILE} = $main->{home};
chdir $main->{home} or die "Unable to chdir to $main->{home}: $!";

sub _counter_file {
    my ( $ctx, $tag ) = @_;
    return File::Spec->catfile( $ctx->{home}, "counter658-$tag.txt" );
}

# The counter path as CODE and template text must spell it:
# forward slashes, so a Windows path is not read as escapes,
# and a quote in a temp path cannot end the literal early.
sub _spelled {
    my ($path) = @_;
    $path =~ s{\\}{/}g;
    $path =~ s/'/\\'/g;
    return $path;
}

# The one fixture shape. A from CODE1, B from CODE2, T from a
# template PERL block in the HTML, and two computed markers,
# ran658-42-<tag> and tt658-56-<tag>, neither spelled in the
# source: 6*7 and 7*8 stand where the answers would be. The
# version rides in the title so a POST cell can prove the
# typed instruction is the one on disk.
sub _instruction {
    my ( $ctx, %args ) = @_;
    my $tag     = $args{tag};
    my $version = $args{version} || 'base';
    my $counter = _spelled( _counter_file( $ctx, $tag ) );
    my @sections = ("TITLE: Pin658 $tag version658-$version");
    push @sections, "BOOKMARK: $args{id}" if $args{id};
    push @sections,
        "HTML: <p>body658-$tag</p>"
      . "[% PERL %] open my \$t658, '>>', '$counter'; print \$t658 'T'; close \$t658;"
      . " print 'tt658-' . (7*8) . '-$tag'; [% END %]"
      . "[% eval('open my \$e658, q{>>}, q{$counter}; print \$e658 q{E};"
      . " close \$e658; print q{ev658-} . (8*9) . q{-$tag}') %]";
    push @sections,
        "CODE1: open my \$a658, '>>', '$counter'; print \$a658 'A'; close \$a658;"
      . " print 'ran658-' . (6*7) . '-$tag';";
    push @sections,
      "CODE2: open my \$b658, '>>', '$counter'; print \$b658 'B'; close \$b658;";
    return join( "\n$sep\n", @sections ) . "\n";
}

# Letters, never lines: the counter is appends of single
# letters with no newline anywhere, counted letter by letter.
sub _counts {
    my ( $ctx, $tag ) = @_;
    my $text = '';
    if ( open my $fh, '<', _counter_file( $ctx, $tag ) ) {
        local $/;
        $text = <$fh> // '';
        close $fh;
    }
    my %counts = map { $_ => 0 } qw(A B T E H);
    $counts{$_}++ for grep { exists $counts{$_} } split //, $text;
    return \%counts;
}

sub _delta {
    my ( $before, $after ) = @_;
    return { map { $_ => $after->{$_} - $before->{$_} } qw(A B T E H) };
}

sub _drain {
    my ($body) = @_;
    return $body // '' if ref($body) ne 'HASH' || ref( $body->{stream} ) ne 'CODE';
    my $out = '';
    $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
    return $out;
}

sub _request {
    my ( $ctx, %args ) = @_;
    my $response = eval {
        my $r = $ctx->{app}->handle(
            remote_addr => '127.0.0.1',
            headers     => {
                host           => '127.0.0.1',
                'content-type' => 'application/x-www-form-urlencoded',
                'Content-Type' => 'application/x-www-form-urlencoded',
            },
            %args,
        );
        [ $r->[0], $r->[1] // '', _drain( $r->[2] ), $r->[3] || {} ];
    };
    return ( $response, $@ );
}

sub _form {
    my %fields = @_;
    return join '&', map { uri_escape($_) . '=' . uri_escape( $fields{$_} ) } sort keys %fields;
}

# Shapes. Each answers true only for the face it names, with
# the computed markers as the rendered-or-shown judge: an
# editor or a source view holds the CODE text and the body
# marker but never ran658-42, a render holds both computed
# markers, and a refusal holds neither an editor nor output.
# A refusal leaks nothing of the page. Not only no editor
# field, no CODE1 heading and no computed marker: no title,
# no version, no BOOKMARK, HTML or CODE2 section, no body
# marker of any fixture, no counter path, no template PERL
# block, and not even the uncomputed halves of the computed
# markers, which stand only in the source text. An error that
# echoes the instruction it refused, whole or in pieces, reds
# here. The read-only 409 is held to the same bar beside its
# own words, since a refusal that appends the page it would
# not store is a disclosure all the same.
sub _no_leak {
    my ($r) = @_;
    # Headers beside the body (Amara's cheap ground): a refusal
    # that leaks the page in a Location or any other header is a
    # disclosure exactly as one that prints it.
    my $headers = ref( $r->[3] ) eq 'HASH'
      ? join "\n", map { $_ . ': ' . ( $r->[3]{$_} // '' ) } sort keys %{ $r->[3] }
      : '';
    my $whole_answer = $r->[2] . "\n" . $headers;
    for my $needle (
        'name="instruction"', 'Pin658',    'version658-', 'BOOKMARK:',
        'HTML:',              'CODE1:',    'CODE2:',      'body658-',
        'counter658-',        '[% PERL',   'ran658-',     'tt658-',     'ev658-',
      )
    {
        return 0 if index( $whole_answer, $needle ) >= 0;
    }
    return 1;
}

# Whole, section by section (Maya's third ground): an editor
# or source that drops a CODE section, truncates the last one,
# or strips the template is a data-loss face, because the user
# saves what was shown. Title and version head, HTML with its
# PERL block and eval helper, both CODE headings, the counter
# path, and the closing words of CODE2, the last section, must
# all stand. The hanging fixtures are not this shape and are
# judged by their own markers.
sub _whole {
    my ( $r, $tag ) = @_;
    # Hanging fixtures whole (Amara's first ground): the loop
    # text itself, its counter and its section heading must
    # stand in the editor or source shown, so a dropped CODE or
    # template section, or a page whose loop never made the
    # fixture, cannot green an AC2 cell. The bounded render
    # premise beside each cell proves the same text really hangs.
    if ( $tag =~ /\Ahang(code|tt|skill)\z/ ) {
        my @needles = (
            'Hang658', "body658-$tag", "counter658-$tag", '$h658',
            'while (1) { sleep 1 }',
            $tag eq 'hangtt' ? ( '[% PERL %]', '[% END %]' ) : ('CODE1:'),
        );
        for my $needle (@needles) {
            return 0 if index( $r->[2], $needle ) < 0;
        }
        return 1;
    }
    if ( $tag eq 'token' ) {
        return index( $r->[2], 'TITLE: Pin658 token version658-safe' ) >= 0
          && index( $r->[2], 'HTML:' ) >= 0
          && index( $r->[2], 'body658-token' ) >= 0
          && index( $r->[2], 'CODE1:' ) < 0
          && index( $r->[2], '[% PERL %]' ) < 0;
    }
    return 1 if $tag !~ /\A(?:saved|root|skill|nobook)\z/;
    for my $needle (
        "TITLE: Pin658 $tag version658-", 'HTML:',      '[% PERL',
        'eval(',                          'CODE1:',     'CODE2:',
        "counter658-$tag",                '$a658',      '$t658',
        '$e658',                          "print \$b658 'B'; close \$b658;",
      )
    {
        return 0 if index( $r->[2], $needle ) < 0;
    }
    return 1;
}

my %shape = (
    editor => sub {
        my ( $r, $tag, $marker ) = @_;
        return $r->[1] =~ m{text/html}
          && index( $r->[2], 'name="instruction"' ) >= 0
          && index( $r->[2], $marker ) >= 0
          && index( $r->[2], "ran658-42-$tag" ) < 0
          && index( $r->[2], "tt658-56-$tag" ) < 0
          && index( $r->[2], "ev658-72-$tag" ) < 0
          && _whole( $r, $tag );
    },
    source => sub {
        my ( $r, $tag, $marker ) = @_;
        return $r->[1] =~ m{text/plain}
          && index( $r->[2], 'CODE1:' ) >= 0
          && index( $r->[2], $marker ) >= 0
          && index( $r->[2], "ran658-42-$tag" ) < 0
          && index( $r->[2], "tt658-56-$tag" ) < 0
          && index( $r->[2], "ev658-72-$tag" ) < 0
          && _whole( $r, $tag );
    },
    render => sub {
        my ( $r, $tag, $marker ) = @_;
        return $r->[1] =~ m{text/html}
          && index( $r->[2], $marker ) >= 0
          && index( $r->[2], "ran658-42-$tag" ) >= 0
          && index( $r->[2], "tt658-56-$tag" ) >= 0
          && index( $r->[2], "ev658-72-$tag" ) >= 0;
    },
    safe_render => sub {
        my ( $r, $tag, $marker ) = @_;
        return $r->[1] =~ m{text/html}
          && index( $r->[2], $marker ) >= 0
          && index( $r->[2], "ran658-42-$tag" ) < 0
          && index( $r->[2], "tt658-56-$tag" ) < 0
          && index( $r->[2], "ev658-72-$tag" ) < 0;
    },
    safe_source => sub {
        my ( $r, $tag, $marker ) = @_;
        return $r->[1] =~ m{text/plain}
          && index( $r->[2], $marker ) >= 0
          && index( $r->[2], 'CODE1:' ) < 0
          && _whole( $r, $tag );
    },
    refusal => sub {
        my ($r) = @_;
        return _no_leak($r);
    },
    # The STRICT refusal, exact: the standing mode contract's
    # plain words and nothing beside them, so no editor field,
    # no form, no Play marker or button and none of the page can
    # ride a refusal that merely changed its status. _no_leak
    # stands in the open beside the equality, never assumed by it.
    invalid_mode => sub {
        my ($r) = @_;
        return $r->[1] =~ m{text/plain}
          && $r->[2] eq "Invalid mode\n"
          && index( $r->[2], 'dd_play' ) < 0
          && index( $r->[2], '<form' ) < 0
          && _no_leak($r);
    },
    autosave => sub {
        my ($r) = @_;
        return $r->[2] =~ /"saved"\s*:\s*1/;
    },
    readonly => sub {
        my ($r) = @_;
        return $r->[2] =~ /read only/i && _no_leak($r);
    },
);

# Seam shapes (651 composition, Ryan ruling 19 Dec 2026). A
# direct Play redirect is exact: plain Redirecting, the one
# expected Location in the marker seat, and none of the page
# in body or headers, so a render in place, a wrong landing
# or a leaking redirect each red. The skill editor standing
# is the editor shape whole beside the read-only words: the
# user's own typed text back to the user, no computed marker.
$shape{redirect} = sub {
    my ( $r, $tag, $marker ) = @_;
    return $r->[1] =~ m{text/plain}
      && $r->[2] eq "Redirecting\n"
      && ( $r->[3]{Location} // '' ) eq $marker
      && _no_leak($r);
};
$shape{readonly_editor} = sub {
    my ($r) = @_;
    return $r->[2] =~ /read only/i && $shape{editor}->(@_);
};

# One cell: status, shape and delta, always all three, so no
# inert cell can pass on a refusal and no refusal can pass on
# a crash. $want is the per-letter delta for A, B and T (0
# inert, 1 executed once); H, the hanging letter, must never
# move in a main-home cell. A refusal's status is any 4xx,
# the developer's to choose, never a 2xx and never a 5xx.
sub _cell {
    my ( $ctx, %args ) = @_;
    my $tag    = $args{tag};
    my $label  = $args{label};
    my $marker = $args{marker} || "body658-$tag";
    my $before = _counts( $ctx, $tag );
    my ( $r, $err ) = _request( $ctx, %{ $args{request} } );
    my $delta = _delta( $before, _counts( $ctx, $tag ) );
    $r ||= [ 0, '', '', {} ];

    if ( $args{status} eq '4xx' ) {
        ok( $r->[0] >= 400 && $r->[0] < 500 && $r->[0] !~ /\A(?:401|404|409)\z/,
            "$label: refused as a bad mode, a 4xx that is never 401, 404 or 409, no fallen-through 2xx or 5xx (got $r->[0])" )
          or diag $err;
    }
    else {
        is( $r->[0], $args{status}, "$label: status $args{status}" ) or diag $err;
    }
    ok( $shape{ $args{shape} }->( $r, $tag, $marker )
          && ( !$args{version} || index( $r->[2], "version658-$args{version}" ) >= 0 ),
        "$label: the answer is the $args{shape} shape whole, computed markers"
          . ( $args{version} ? " and the typed version $args{version}" : '' ) . " judged" )
      or diag "type $r->[1], body starts: " . substr( $r->[2], 0, 200 );
    my $want = $args{want};
    is_deeply(
        $delta,
        { A => $want, B => $want, T => $want, E => $want, H => 0 },
        $want
        ? "$label: CODE1, CODE2, the template PERL block and the template eval helper each execute exactly once"
        : "$label: counter +0, CODE1, CODE2, the template PERL block and the eval helper all inert"
    );
    return $r;
}

# One stray-mode cell. The status is unruled, so two honest
# answers pass and nothing else does: a 4xx refusal that leaks
# no source, or a 200 in one of the named inert shapes, whose
# own definition already forbids both computed markers. A 5xx,
# a redirect, a render, or a refusal carrying the page all red,
# and the counter must not move whatever answered - inert
# never executes in any mode spelling, which is the whole
# point of the ground.
sub _stray_cell {
    my ( $ctx, %args ) = @_;
    my $tag    = $args{tag};
    my $label  = $args{label};
    my $marker = "body658-$tag";
    my $before = _counts( $ctx, $tag );
    my ( $r, $err ) = _request( $ctx, %{ $args{request} } );
    my $delta = _delta( $before, _counts( $ctx, $tag ) );
    $r ||= [ 0, '', '', {} ];
    ok( $r->[0] == 200
          || ( $r->[0] >= 400 && $r->[0] < 500 && $r->[0] !~ /\A(?:401|404|409)\z/ ),
        "$label: the route's inert 200 or a bad-mode 4xx, never 401, 404, 409 or a 5xx (got $r->[0])" )
      or diag $err;
    my $honest = $r->[0] >= 400
      ? $shape{refusal}->( $r, $tag, $marker )
      : grep { $shape{$_}->( $r, $tag, $marker ) } @{ $args{shapes} };
    ok( $honest,
        "$label: a refusal leaking no source, or the inert shape whole with no computed marker" )
      or diag "type $r->[1], body starts: " . substr( $r->[2], 0, 200 );
    is_deeply( $delta, { A => 0, B => 0, T => 0, E => 0, H => 0 },
        "$label: counter +0, a stray mode never executes the page" );
    return $r;
}

# One direct Play landing, two cells whole: the POST is a 303
# to the exact destination with the counter +0, before any
# preparation, and the GET it names renders with each surface
# exactly once. The landing follows the Location the POST
# actually answered where it is a landing at all; a POST that
# rendered in place has already red above, and the expected
# landing is then read so the GET cell still judges the page.
sub _redirect_and_landing {
    my ( $ctx, %args ) = @_;
    my $r = _cell( $ctx, tag => $args{tag}, want => 0, status => 303,
        shape => 'redirect', marker => $args{location},
        label => $args{label}, request => $args{request} );
    my $location = $r->[3]{Location} // '';
    $location = $args{location}
      if $location !~ m{\A/app/[^?]+\?dd_render=1\z};
    my ( $path, $query ) = split /\?/, $location, 2;
    # Iris ground: the landing judges the TYPED version, not
    # merely the shared body marker, so a composition that
    # redirects without storing and lands on the standing page
    # reds exactly as one that never redirects.
    return _cell( $ctx, tag => $args{tag}, want => 1, status => 200,
        shape => 'render', version => $args{version},
        label => "$args{label}, the landing GET",
        request => { path => $path, method => 'GET', query => $query } );
}

# Disk byte for byte, never a substring (Amara's cheap ground):
# the standing canonical form of the one typed instruction,
# rebuilt here from the fixture itself with the empty STASH
# section the store writes after BOOKMARK, so a truncated file,
# both versions standing together, or a dropped section reds
# exactly as the wrong version does.
sub _disk_like {
    my ( $ctx, $id, $needle, $label ) = @_;
    my ($version) = $needle =~ /version658-(\w+)/;
    my %tag_for = ( pin658 => 'saved', root658 => 'root', rename658 => 'saved' );
    my $expected = _instruction( $ctx, tag => $tag_for{$id}, id => $id, version => $version );
    $expected =~ s/(BOOKMARK: \Q$id\E\n)/$1$sep\nSTASH: \n/;
    my $disk = eval { $ctx->{store}->read_saved_entry($id) } // '';
    is( $disk, $expected, $label )
      or diag "disk for $id starts: " . substr( $disk, 0, 200 );
    return $disk;
}

sub _read_file {
    my ($path) = @_;
    open my $fh, '<', $path or return '';
    local $/;
    my $text = <$fh> // '';
    close $fh;
    return $text;
}

# ----------------------------------------------------------------
# Saved page. Premise first: the fixture really executes, each
# surface once, before any inert cell is believed.
# ----------------------------------------------------------------
{
    $main->{store}->save_page(
        Developer::Dashboard::PageDocument->from_instruction(
            _instruction( $main, tag => 'saved', id => 'pin658' ) ) );

    _cell( $main, tag => 'saved', want => 1, status => 200, shape => 'render',
        label => '658 premise saved: GET /app/pin658 renders',
        request => { path => '/app/pin658', method => 'GET' } );

    _cell( $main, tag => 'saved', want => 0, status => 200, shape => 'editor',
        label => '658 AC1 saved: editor GET with an ordinary parameter',
        request => { path => '/app/pin658/edit', method => 'GET', query => 'probe658=1' } );
    _cell( $main, tag => 'saved', want => 0, status => 200, shape => 'source',
        label => '658 AC1 saved: source GET with an ordinary parameter',
        request => { path => '/app/pin658/source', method => 'GET', query => 'probe658=1' } );
    _cell( $main, tag => 'saved', want => 0, status => 200, shape => 'source',
        label => '658 AC1 saved: source POST',
        request => { path => '/app/pin658/source', method => 'POST', body => 'probe658=1' } );
    _cell( $main, tag => 'saved', want => 0, status => 200, shape => 'editor',
        label => '658 AC1 saved: editor POST carrying no instruction',
        request => { path => '/app/pin658/edit', method => 'POST', body => 'probe658=1' } );

    # The editor POST in every mode the form can carry, each
    # with a typed version the disk must then hold.
    for my $case (
        [ 'mode=edit',   'editor', 'vedit',   { mode => 'edit' } ],
        [ 'mode=source', 'source', 'vsource', { mode => 'source' } ],
        [ 'no mode at all', 'editor', 'vdefault', {} ],
      )
    {
        my ( $name, $shape, $version, $extra ) = @{$case};
        _cell( $main, tag => 'saved', want => 0, status => 200, shape => $shape, version => $version,
            label => "658 AC1 saved: editor POST $name",
            request => {
                path => '/app/pin658/edit', method => 'POST',
                body => _form(
                    %{$extra}, probe658 => 1,
                    instruction => _instruction( $main, tag => 'saved', id => 'pin658', version => $version ),
                ),
            } );
        _disk_like( $main, 'pin658', "version658-$version",
            "658 AC1 saved: editor POST $name stored the typed instruction, inert is not dropped" );
    }

    # Play's marked save is the same handler: answered in edit
    # or source it is a save, never an execution.
    for my $case (
        [ 'mode=edit',   'editor', 'vplayedit' ],
        [ 'mode=source', 'source', 'vplaysource' ],
      )
    {
        my ( $name, $shape, $version ) = @{$case};
        my ($mode) = $name =~ /mode=(\w+)/;
        _cell( $main, tag => 'saved', want => 0, status => 200, shape => $shape, version => $version,
            label => "658 AC1 saved: dd_play POST $name",
            request => {
                path => '/app/pin658', method => 'POST', query => 'dd_play=1',
                body => _form(
                    mode => $mode, probe658 => 1,
                    instruction => _instruction( $main, tag => 'saved', id => 'pin658', version => $version ),
                ),
            } );
        _disk_like( $main, 'pin658', "version658-$version",
            "658 AC1 saved: dd_play POST $name stored the typed instruction" );
    }

    # Unknown modes refuse. The instruction carried is the one
    # different version, so a refusal that saves first reds
    # on disk; the page
    # standing afterwards is asserted, never assumed.
    my $standing = _instruction( $main, tag => 'saved', id => 'pin658', version => 'vbogus' );
    _cell( $main, tag => 'saved', want => 0, status => '4xx', shape => 'refusal',
        label => '658 AC1 saved: editor POST an unknown mode',
        request => {
            path => '/app/pin658/edit', method => 'POST',
            body => _form( mode => 'bogus658', probe658 => 1, instruction => $standing ),
        } );
    _cell( $main, tag => 'saved', want => 0, status => '4xx', shape => 'refusal',
        label => '658 AC1 saved: dd_play POST an unknown mode',
        request => {
            path => '/app/pin658', method => 'POST', query => 'dd_play=1',
            body => _form( mode => 'bogus658', probe658 => 1, instruction => $standing ),
        } );
    _disk_like( $main, 'pin658', 'version658-vplaysource',
        '658 AC1 saved: the page still stands whole after the unknown mode refusals' );

    # AC4 with the 612 behaviour held: a blur autosave is a
    # save and nothing else, the render after it executes
    # once, and Play posts the typed page and executes it once.
    _cell( $main, tag => 'saved', want => 0, status => 200, shape => 'autosave',
        label => '658 AC4 saved: blur autosave',
        request => {
            path => '/app/pin658/edit', method => 'POST',
            body => _form(
                dd_autosave => 1,
                instruction => _instruction( $main, tag => 'saved', id => 'pin658', version => 'vauto' ),
            ),
        } );
    _disk_like( $main, 'pin658', 'version658-vauto',
        '658 AC4 saved: the autosave stored the typed instruction' );
    _cell( $main, tag => 'saved', want => 1, status => 200, shape => 'render',
        label => '658 AC4 saved: render after the autosave',
        request => { path => '/app/pin658', method => 'GET' } );
    _cell( $main, tag => 'saved', want => 1, status => 200, shape => 'render',
        label => '658 AC4 saved: Play, dd_play POST mode=render',
        request => {
            path => '/app/pin658', method => 'POST', query => 'dd_play=1',
            body => _form(
                mode => 'render',
                instruction => _instruction( $main, tag => 'saved', id => 'pin658', version => 'vplay' ),
            ),
        } );
    _disk_like( $main, 'pin658', 'version658-vplay',
        '658 AC4 saved: Play stored the typed instruction it rendered' );
}

# ----------------------------------------------------------------
# Root instruction: the free-form editor's own POST and GET,
# wider parameters than render ever sees.
# ----------------------------------------------------------------
{
    my $root = sub { _instruction( $main, tag => 'root', id => 'root658', version => $_[0] ) };

    # 651 merged (seam B): a saved root Play no longer renders
    # at the root it was typed into. It saves, answers 303 to
    # the page with the counter +0, and CODE runs exactly once
    # on the landing GET, which is the premise this fixture
    # really executes.
    _redirect_and_landing( $main, tag => 'root',
        location => '/app/root658?dd_render=1',
        version => 'base',
        label => '658 premise root: instruction POST mode=render, saved Play redirects',
        request => { path => '/', method => 'POST',
            body => _form( mode => 'render', instruction => $root->('base') ) } );
    _disk_like( $main, 'root658', 'version658-base',
        '658 premise root: the redirected Play stored the typed instruction whole before the landing' );

    for my $case (
        [ 'mode=edit',      'editor', 'vedit',    { mode => 'edit' } ],
        [ 'mode=source',    'source', 'vsource',  { mode => 'source' } ],
        [ 'no mode at all', 'editor', 'vdefault', {} ],
      )
    {
        my ( $name, $shape, $version, $extra ) = @{$case};
        _cell( $main, tag => 'root', want => 0, status => 200, shape => $shape, version => $version,
            label => "658 AC1 root: instruction POST $name",
            request => { path => '/', method => 'POST',
                body => _form( %{$extra}, probe658 => 1, instruction => $root->($version) ) } );
        _disk_like( $main, 'root658', "version658-$version",
            "658 AC1 root: instruction POST $name stored the typed instruction" );
    }

    _cell( $main, tag => 'root', want => 0, status => 200, shape => 'source',
        label => '658 AC1 root: instruction in the query, mode=source',
        request => { path => '/', method => 'GET',
            query => 'mode=source&probe658=1&instruction=' . uri_escape( $root->('vdefault') ) } );
    _cell( $main, tag => 'root', want => 0, status => '4xx', shape => 'refusal',
        label => '658 AC1 root: instruction POST an unknown mode',
        request => { path => '/', method => 'POST',
            body => _form( mode => 'bogus658', probe658 => 1, instruction => $root->('vbogus') ) } );
    _disk_like( $main, 'root658', 'version658-vdefault',
        '658 AC1 root: the page still stands whole after the unknown mode refusal' );
}

# ----------------------------------------------------------------
# Transient token: no BOOKMARK, the page carried in the URL.
# ----------------------------------------------------------------
my $token;
{
    my $page = Developer::Dashboard::PageDocument->from_instruction(
        "TITLE: Pin658 token version658-safe\n$sep\nHTML: <p>body658-token</p>\n" );
    ($token) = $main->{store}->editable_url($page) =~ /token=(.+)\z/;
    ok( defined $token && length $token,
        '658 premise token: the store mints a safe transient token for the mode matrix' );

    _cell( $main, tag => 'token', want => 0, status => 200, shape => 'safe_render', version => 'safe',
        label => '658 premise safe token: mode=render',
        request => { path => '/', method => 'GET', query => "mode=render&token=$token" } );
    _cell( $main, tag => 'token', want => 0, status => 200, shape => 'editor',
        label => '658 AC1 token: mode=edit with an ordinary parameter',
        request => { path => '/', method => 'GET', query => "mode=edit&probe658=1&token=$token" } );
    _cell( $main, tag => 'token', want => 0, status => 200, shape => 'safe_source',
        label => '658 AC1 token: mode=source',
        request => { path => '/', method => 'GET', query => "mode=source&probe658=1&token=$token" } );
    _cell( $main, tag => 'token', want => 0, status => 200, shape => 'editor',
        label => '658 AC1 token: no mode at all, the editor default',
        request => { path => '/', method => 'GET', query => "token=$token" } );
    _cell( $main, tag => 'token', want => 0, status => '4xx', shape => 'refusal',
        label => '658 AC1 token: an unknown mode',
        request => { path => '/', method => 'GET', query => "mode=bogus658&token=$token" } );
}

my $caller_code_token;
{
    my $page = Developer::Dashboard::PageDocument->from_instruction(
        _instruction( $main, tag => 'token-code' ) );
    ($caller_code_token) = $main->{store}->editable_url($page) =~ /token=(.+)\z/;
    ok( defined $caller_code_token && length $caller_code_token,
        '546 premise token: the store mints a CODE-bearing caller token' );
    for my $readonly ( 0, 1 ) {
        $main->{config}->save_global_web_settings( no_editor => $readonly );
        for my $case (
            [ 'render', 'mode=render&token=' . $caller_code_token ],
            [ 'edit', 'mode=edit&token=' . $caller_code_token ],
            [ 'source', 'mode=source&token=' . $caller_code_token ],
            [ 'default', 'token=' . $caller_code_token ],
            [ 'unknown', 'mode=bogus658&token=' . $caller_code_token ],
          )
        {
            my $before = _counts( $main, 'token-code' );
            my ( $response, $error ) = _request( $main,
                path => '/', method => 'GET', query => $case->[1] );
            my $delta = _delta( $before, _counts( $main, 'token-code' ) );
            ok( $response && $response->[0] == 403 && _no_leak($response)
                  && $delta->{A} == 0 && $delta->{B} == 0
                  && $delta->{T} == 0 && $delta->{E} == 0 && $delta->{H} == 0,
                "546 caller CODE token is refused before execution, mode=$readonly $case->[0]" )
              or diag $error;
        }
    }
    $main->{config}->save_global_web_settings( no_editor => 0 );
}

# ----------------------------------------------------------------
# Skill page, staged as an installed skill shipping its own
# dashboards folder, the t/1191 shape. AC1 for its editor and
# source routes, AC3 for the named render entry points
# that today ignore mode=source and render: the /app fallback, the
# dd_render navigation, the /skill route, the /skill bookmarks
# route, and an internal saved bookmark forwarding into it.
# ----------------------------------------------------------------
my $skill_file;
my $skill_text;
{
    $skill_text = _instruction( $main, tag => 'skill', id => 'skill658/page658' );
    my $dir = File::Spec->catdir( $main->{home}, '.developer-dashboard', 'skills', 'skill658', 'dashboards' );
    make_path($dir);
    $skill_file = File::Spec->catfile( $dir, 'page658' );
    open my $fh, '>', $skill_file or die "write $skill_file: $!";
    print {$fh} $skill_text;
    close $fh or die "close $skill_file: $!";

    # An internal saved bookmark whose whole content is the
    # skill path, so a mode on the incoming query is forwarded
    # into the dispatcher exactly as a browser would send it.
    my $dashboards = File::Spec->catdir( $main->{home}, '.developer-dashboard', 'dashboards' );
    make_path($dashboards);
    my $forward = File::Spec->catfile( $dashboards, 'fwd658' );
    open my $ffh, '>', $forward or die "write $forward: $!";
    print {$ffh} "/app/skill658/page658\n";
    close $ffh or die "close $forward: $!";

    _cell( $main, tag => 'skill', want => 1, status => 200, shape => 'render',
        label => '658 premise skill: GET /app/skill658/page658 renders',
        request => { path => '/app/skill658/page658', method => 'GET' } );

    _cell( $main, tag => 'skill', want => 0, status => 200, shape => 'editor',
        label => '658 AC1 skill: editor GET',
        request => { path => '/app/skill658/page658/edit', method => 'GET', query => 'probe658=1' } );
    _cell( $main, tag => 'skill', want => 0, status => 200, shape => 'source',
        label => '658 AC1 skill: source route GET',
        request => { path => '/app/skill658/page658/source', method => 'GET', query => 'probe658=1' } );

    for my $case (
        [ 'the /app fallback', '/app/skill658/page658', 'mode=source&probe658=1' ],
        [ 'the dd_render navigation', '/app/skill658/page658', 'dd_render=1&mode=source' ],
        [ 'the /skill route', '/skill/skill658/page658', 'mode=source&probe658=1' ],
        [ 'the /skill bookmarks route', '/skill/skill658/bookmarks/page658', 'mode=source' ],
        [ 'an internal bookmark forward', '/app/fwd658', 'mode=source' ],
      )
    {
        my ( $name, $path, $query ) = @{$case};
        _cell( $main, tag => 'skill', want => 0, status => 200, shape => 'source',
            label => "658 AC3 skill: mode=source through $name shows source",
            request => { path => $path, method => 'GET', query => $query } );
    }

    _cell( $main, tag => 'skill', want => 1, status => 200, shape => 'render',
        label => '658 AC4 skill: the /skill route with no mode still renders',
        request => { path => '/skill/skill658/page658', method => 'GET' } );

    _cell( $main, tag => 'skill', want => 0, status => 200, shape => 'source',
        label => '658 AC1 skill: editor POST mode=source',
        request => { path => '/app/skill658/page658/edit', method => 'POST',
            body => _form( mode => 'source', probe658 => 1, instruction => $skill_text ) } );
    _cell( $main, tag => 'skill', want => 0, status => '4xx', shape => 'refusal',
        label => '658 AC1 skill: editor POST an unknown mode carrying a different version',
        request => { path => '/app/skill658/page658/edit', method => 'POST',
            body => _form( mode => 'bogus658',
                instruction => _instruction( $main, tag => 'skill', id => 'skill658/page658', version => 'vbogus' ) ) } );
    _cell( $main, tag => 'skill', want => 0, status => '4xx', shape => 'refusal',
        label => '658 AC3 skill: an unknown mode on the render route AC3 makes read the mode',
        request => { path => '/app/skill658/page658', method => 'GET', query => 'mode=bogus658' } );

    # The standing 409 controls: a skill edit and a skill
    # autosave are refused before anything is prepared today,
    # and the fix must keep them refused and inert, never
    # stored and never executed on the way to the refusal.
    # Ryan ruling (seam C, 19 Dec 2026): 651 wins an explicit
    # skill edit. The 409 answers the editor standing with the
    # typed text whole, a version the disk never held, the
    # read-only words and the counter +0; the disk is judged
    # byte for byte below. 658 no-leak stands for the autosave
    # plain 409 beside it and for every 400 in this file.
    _cell( $main, tag => 'skill', want => 0, status => 409, shape => 'readonly_editor',
        version => 'vskill409',
        label => '658 control skill: editor POST mode=edit is the editor standing at the read-only 409',
        request => { path => '/app/skill658/page658/edit', method => 'POST',
            body => _form( mode => 'edit',
                instruction => _instruction( $main, tag => 'skill', id => 'skill658/page658', version => 'vskill409' ) ) } );
    _cell( $main, tag => 'skill', want => 0, status => 409, shape => 'readonly',
        label => '658 control skill: blur autosave is the read-only 409',
        request => { path => '/app/skill658/page658/edit', method => 'POST',
            body => _form( dd_autosave => 1, instruction => $skill_text ) } );

    # AC4: Play on a skill page renders the typed page once
    # and writes nothing. The typed body marker differs from
    # the file's, so rendered-typed and disk-untouched are
    # both judged on evidence.
    my $typed = $skill_text;
    $typed =~ s/body658-skill/body658-typed/;
    _cell( $main, tag => 'skill', want => 1, status => 200, shape => 'render',
        marker => 'body658-typed',
        label => '658 AC4 skill: Play, editor POST mode=render of the typed page',
        request => { path => '/app/skill658/page658/edit', method => 'POST',
            body => _form( mode => 'render', instruction => $typed ) } );
    is( _read_file($skill_file), $skill_text,
        '658 AC4 skill: the skill file on disk is byte for byte unchanged after source, refusals, 409s and Play' );
}

# ----------------------------------------------------------------
# Stray modes (Maya's pin-attack ground, relayed by Ryan
# 19 Dec 2026). Every fixture above has already executed on a
# real render, so no cell here can pass on a page that never
# worked. A named edit or source route is inert in any mode
# spelling: render itself, an unknown mode, case and
# whitespace variants, an empty mode, a duplicated mode, the
# other inert mode, and query and body modes that disagree,
# with and without an instruction. Today the named routes
# prepare the page whatever the mode says, so the counter
# moves in cell after cell, and an editor POST whose query
# says render over a body that says edit renders outright. A
# fix that gates preparation on the mode parameter instead of
# the route fails the render cells exactly as today does. The
# one mode that is never a stray is a lone render beside an
# instruction: that is Play, pinned executing once above.
# ----------------------------------------------------------------
{
    for my $route (
        [ 'saved editor', '/app/pin658/edit',            'saved', 'editor', 'source' ],
        [ 'saved source', '/app/pin658/source',          'saved', 'source', 'editor' ],
        [ 'skill editor', '/app/skill658/page658/edit',  'skill', 'editor', 'source' ],
        [ 'skill source', '/app/skill658/page658/source','skill', 'source', 'editor' ],
      )
    {
        my ( $name, $path, $tag, $own, $other ) = @{$route};
        my $other_mode = $other eq 'editor' ? 'edit' : 'source';
        for my $case (
            [ 'mode=render',              'mode=render',        [$own] ],
            [ 'an unknown mode',          'mode=bogus658',      [$own] ],
            [ 'mode=RENDER',              'mode=RENDER',        [$own] ],
            [ 'render with a trailing space', 'mode=render%20', [$own] ],
            [ 'an empty mode',            'mode=',              [$own] ],
            [ "the other inert mode, mode=$other_mode", "mode=$other_mode", [ $own, $other ] ],
          )
        {
            my ( $what, $query, $shapes ) = @{$case};
            _stray_cell( $main, tag => $tag, shapes => $shapes,
                label => "658 stray $name: GET carrying $what",
                request => { path => $path, method => 'GET', query => "$query&probe658=1" } );
        }
    }

    # A duplicated mode, both orders: whichever one a parser
    # keeps, the source route executes nothing.
    for my $query ( 'mode=source&mode=render', 'mode=render&mode=source' ) {
        _stray_cell( $main, tag => 'saved', shapes => ['source'],
            label => "658 stray saved source: duplicated $query",
            request => { path => '/app/pin658/source', method => 'GET', query => $query } );
    }

    # Query against body, no instruction anywhere, so render
    # can only be a stray: both orders on the source route, a
    # lone body render there, and the editor POST that carries
    # nothing to play.
    for my $case (
        [ 'saved source POST, query render over body source', 'saved', '/app/pin658/source', 'mode=render', 'mode=source', ['source'] ],
        [ 'saved source POST, query source over body render', 'saved', '/app/pin658/source', 'mode=source', 'mode=render', ['source'] ],
        [ 'saved source POST, a lone body mode=render', 'saved', '/app/pin658/source', '', 'mode=render', ['source'] ],
        [ 'saved editor POST no instruction, query render over body edit', 'saved', '/app/pin658/edit', 'mode=render', 'mode=edit', ['editor'] ],
        [ 'skill source POST, query render over body source', 'skill', '/app/skill658/page658/source', 'mode=render', 'mode=source', ['source'] ],
      )
    {
        my ( $name, $tag, $path, $query, $body, $shapes ) = @{$case};
        _stray_cell( $main, tag => $tag, shapes => $shapes,
            label => "658 stray $name",
            request => { path => $path, method => 'POST', body => $body,
                ( $query ne '' ? ( query => $query ) : () ) } );
    }

    # Query against body beside an instruction. The instruction
    # is byte for byte the one already standing, so a refusal
    # that stores first and one that stores nothing are judged
    # on execution alone, and the disk is read again below. A
    # lone render here would be Play; a render contradicted by
    # an edit, in either order, executes nothing - refusing
    # the disagreement and answering it inertly are both
    # honest, rendering it is not.
    my $saved_text = _instruction( $main, tag => 'saved', id => 'pin658', version => 'vplay' );
    my $root_text  = _instruction( $main, tag => 'root', id => 'root658', version => 'vdefault' );
    for my $case (
        [ 'saved editor POST, query render over body edit', 'saved', '/app/pin658/edit', 'mode=render', 'edit', $saved_text, ['editor'] ],
        [ 'saved editor POST, query edit over body render', 'saved', '/app/pin658/edit', 'mode=edit', 'render', $saved_text, ['editor'] ],
        [ 'saved editor POST, query render over body source', 'saved', '/app/pin658/edit', 'mode=render', 'source', $saved_text, [ 'editor', 'source' ] ],
        [ 'root instruction POST, query render over body edit', 'root', '/', 'mode=render', 'edit', $root_text, ['editor'] ],
        [ 'root instruction POST, query edit over body render', 'root', '/', 'mode=edit', 'render', $root_text, ['editor'] ],
        [ 'skill editor POST, query render over body edit', 'skill', '/app/skill658/page658/edit', 'mode=render', 'edit', $skill_text, [ 'editor', 'source' ] ],
        [ 'skill editor POST, query edit over body render', 'skill', '/app/skill658/page658/edit', 'mode=edit', 'render', $skill_text, [ 'editor', 'source' ] ],
      )
    {
        my ( $name, $tag, $path, $query, $mode, $text, $shapes ) = @{$case};
        _stray_cell( $main, tag => $tag, shapes => $shapes,
            label => "658 stray $name, instruction standing",
            request => { path => $path, method => 'POST', query => $query,
                body => _form( mode => $mode, probe658 => 1, instruction => $text ) } );
    }

    # The token face, where the mode is the selector itself: a
    # case or whitespace variant of render is an unknown mode
    # and refuses under the standing ruling, leaking nothing;
    # an empty mode is the editor default or a refusal; and a
    # body mode contradicting the query executes nothing in
    # either order.
    _cell( $main, tag => 'token', want => 0, status => '4xx', shape => 'refusal',
        label => '658 stray token: mode=RENDER is an unknown mode',
        request => { path => '/', method => 'GET', query => "mode=RENDER&token=$token" } );
    _cell( $main, tag => 'token', want => 0, status => '4xx', shape => 'refusal',
        label => '658 stray token: render with a trailing space is an unknown mode',
        request => { path => '/', method => 'GET', query => "mode=render%20&token=$token" } );
    _cell( $main, tag => 'root', want => 0, status => '4xx', shape => 'refusal',
        label => '658 stray root: instruction POST mode=RENDER is an unknown mode',
        request => { path => '/', method => 'POST',
            body => _form( mode => 'RENDER', instruction => $root_text ) } );
    _stray_cell( $main, tag => 'token', shapes => ['editor'],
        label => '658 stray token: an empty mode',
        request => { path => '/', method => 'GET', query => "mode=&token=$token" } );
    _stray_cell( $main, tag => 'token', shapes => ['safe_source'],
        label => '658 stray token: POST query source over body render',
        request => { path => '/', method => 'POST', query => "mode=source&token=$token", body => 'mode=render' } );
    _stray_cell( $main, tag => 'token', shapes => [ 'editor', 'safe_source' ],
        label => '658 stray token: POST query render over body source',
        request => { path => '/', method => 'POST', query => "mode=render&token=$token", body => 'mode=source' } );

    # Nothing the stray cells touched moved on disk.
    _disk_like( $main, 'pin658', 'version658-vplay',
        '658 stray saved: the page still stands whole after every stray mode' );
    _disk_like( $main, 'root658', 'version658-vdefault',
        '658 stray root: the page still stands whole after every stray mode' );
    is( _read_file($skill_file), $skill_text,
        '658 stray skill: the skill file is byte for byte unchanged after every stray mode' );
}

# ----------------------------------------------------------------
# The rest of Maya's matrix. A render marker on a named editor
# or source is a stray like any mode; skill mode=source in a
# POST body, which the dispatcher merges whatever the method,
# shows source on each named entry point; an unknown mode
# refuses on each, not the /app fallback alone; each
# entry point with no mode still renders, so a fix defaulting
# one to source breaks Play in the open; and an autosave
# carrying an unknown mode refuses without storing, since the
# cheapest fix saves first and reads the mode after.
# ----------------------------------------------------------------
{
    for my $case (
        [ 'saved editor', 'saved', '/app/pin658/edit', 'editor' ],
        [ 'saved source', 'saved', '/app/pin658/source', 'source' ],
        [ 'skill editor', 'skill', '/app/skill658/page658/edit', 'editor' ],
        [ 'skill source', 'skill', '/app/skill658/page658/source', 'source' ],
      )
    {
        my ( $name, $tag, $path, $shape ) = @{$case};
        _stray_cell( $main, tag => $tag, shapes => [$shape],
            label => "658 stray $name: GET carrying dd_render=1",
            request => { path => $path, method => 'GET', query => 'dd_render=1&probe658=1' } );
    }
    for my $case (
        [ 'saved editor', '/app/pin658/edit', 'editor' ],
        [ 'saved source', '/app/pin658/source', 'source' ],
      )
    {
        my ( $name, $path, $shape ) = @{$case};
        _stray_cell( $main, tag => 'saved', shapes => [$shape],
            label => "658 stray $name: GET carrying dd_play=1 and mode=render, nothing to play",
            request => { path => $path, method => 'GET', query => 'dd_play=1&mode=render' } );
    }

    for my $case (
        [ 'the /app fallback', '/app/skill658/page658' ],
        [ 'the /skill route', '/skill/skill658/page658' ],
        [ 'the /skill bookmarks route', '/skill/skill658/bookmarks/page658' ],
        [ 'an internal bookmark forward', '/app/fwd658' ],
      )
    {
        my ( $name, $path ) = @{$case};
        _cell( $main, tag => 'skill', want => 0, status => 200, shape => 'source',
            label => "658 AC3 skill: POST body mode=source through $name shows source",
            request => { path => $path, method => 'POST', body => 'mode=source&probe658=1' } );
    }

    for my $case (
        [ 'the dd_render navigation', '/app/skill658/page658', 'dd_render=1&mode=bogus658' ],
        [ 'the /skill route', '/skill/skill658/page658', 'mode=bogus658' ],
        [ 'the /skill bookmarks route', '/skill/skill658/bookmarks/page658', 'mode=bogus658' ],
        [ 'an internal bookmark forward', '/app/fwd658', 'mode=bogus658' ],
      )
    {
        my ( $name, $path, $query ) = @{$case};
        _cell( $main, tag => 'skill', want => 0, status => '4xx', shape => 'refusal',
            label => "658 AC3 skill: an unknown mode through $name refuses, leaking nothing",
            request => { path => $path, method => 'GET', query => $query } );
    }

    for my $case (
        [ 'the /skill bookmarks route with no mode', '/skill/skill658/bookmarks/page658', '' ],
        [ 'an internal bookmark forward with no mode', '/app/fwd658', '' ],
        [ 'the dd_render navigation with no mode', '/app/skill658/page658', 'dd_render=1' ],
      )
    {
        my ( $name, $path, $query ) = @{$case};
        _cell( $main, tag => 'skill', want => 1, status => 200, shape => 'render',
            label => "658 AC4 skill: $name still renders",
            request => { path => $path, method => 'GET', ( $query ne '' ? ( query => $query ) : () ) } );
    }

    _cell( $main, tag => 'saved', want => 0, status => '4xx', shape => 'refusal',
        label => '658 unknown saved: a blur autosave carrying an unknown mode and a different version',
        request => { path => '/app/pin658/edit', method => 'POST',
            body => _form( dd_autosave => 1, mode => 'bogus658',
                instruction => _instruction( $main, tag => 'saved', id => 'pin658', version => 'vbogusauto' ) ) } );
    _disk_like( $main, 'pin658', 'version658-vplay',
        '658 unknown saved: the refused autosave stored nothing, the old version stands' );
    _cell( $main, tag => 'root', want => 0, status => '4xx', shape => 'refusal',
        label => '658 unknown root: an autosave carrying an unknown mode and a different version',
        request => { path => '/', method => 'POST',
            body => _form( dd_autosave => 1, mode => 'bogus658',
                instruction => _instruction( $main, tag => 'root', id => 'root658', version => 'vbogusauto' ) ) } );
    _disk_like( $main, 'root658', 'version658-vdefault',
        '658 unknown root: the refused autosave stored nothing, the old version stands' );
}

# ----------------------------------------------------------------
# STRICT ruling (Ryan, 19 Dec 2026, issue 658 comment
# 7869220622). The delivered skill mode=edit editor on a render
# route is not accepted: the editor it hands out carries the
# Play CODE execution path, and no save, the read-only 409s
# included, cures an execution path nobody pinned. AC3 names
# source on those routes, never edit, so edit there joins the
# modes the route does not accept and refuses before prepare,
# at the standing mode contract's exact answer, 400 and the
# words Invalid mode alone (page_request_mode's bad flag, as
# both dispatch faces already answer it) - no editor field, no
# form, no Play marker or button, and none of the page. The
# standing NAMED skill editor and its designed Play under AC4
# are untouched, and mode=source inert under AC3 stands; the
# controls at the end of this block hold all three in the open,
# so a fix that refuses edit everywhere, or source with it,
# reds here and not in some later suite.
#
# The forward half is the collapse. An internal bookmark forward
# merges bookmark, incoming query and body into one parameter
# hash, body last, and dispatches a bare GET, so a query mode
# the body contradicts is gone before any mode judgement runs:
# query mode=edit over body mode=render executes today, source
# and an unknown mode the same, and the reverses disclose an
# editor or a source a render query never asked for. A
# contradicted or unknown mode through the forward refuses 400
# before execution, in either order, beside an instruction too.
# Agreement is not contradiction: query and body both source
# still show source, both render still render once. In-scope
# destinations only: the destination pinned is the skill page,
# the route AC3 makes read the mode. The saved render route
# carrying a mode, direct or forwarded, its own query included,
# is pinned as today in the Amara round below, so no fix here
# can change it silently in either direction.
# ----------------------------------------------------------------
{
    # Premise in this block, not borrowed from above: the skill
    # fixture renders and each surface executes exactly once,
    # before any refusal below is believed.
    _cell( $main, tag => 'skill', want => 1, status => 200, shape => 'render',
        label => '658 strict premise skill: GET /app/skill658/page658 renders once first',
        request => { path => '/app/skill658/page658', method => 'GET' } );

    for my $case (
        [ 'the /app fallback', '/app/skill658/page658', 'mode=edit&probe658=1' ],
        [ 'the dd_render navigation', '/app/skill658/page658', 'dd_render=1&mode=edit' ],
        [ 'the /skill route', '/skill/skill658/page658', 'mode=edit&probe658=1' ],
        [ 'the /skill bookmarks route', '/skill/skill658/bookmarks/page658', 'mode=edit' ],
        [ 'an internal bookmark forward', '/app/fwd658', 'mode=edit' ],
      )
    {
        my ( $name, $path, $query ) = @{$case};
        _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
            label => "658 strict skill: GET mode=edit through $name refused 400 before prepare, no editor and no Play path",
            request => { path => $path, method => 'GET', query => $query } );
    }

    for my $case (
        [ 'the /app fallback', '/app/skill658/page658', '' ],
        [ 'the /app fallback carrying the dd_render marker', '/app/skill658/page658', 'dd_render=1' ],
        [ 'the /skill route', '/skill/skill658/page658', '' ],
        [ 'the /skill bookmarks route', '/skill/skill658/bookmarks/page658', '' ],
        [ 'an internal bookmark forward', '/app/fwd658', '' ],
      )
    {
        my ( $name, $path, $query ) = @{$case};
        _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
            label => "658 strict skill: POST body mode=edit through $name refused 400 before prepare",
            request => { path => $path, method => 'POST', body => 'mode=edit&probe658=1',
                ( $query ne '' ? ( query => $query ) : () ) } );
    }

    # An instruction or an autosave marker beside the edit buys
    # nothing: the version carried differs from the file's, so a
    # refusal that stored first reds on the disk read below, and
    # no dd_play marker stands anywhere here, because the marked
    # Play save is the named editor's own path, never a render
    # route. A query edit with a modeless body, and query and
    # body agreeing on edit, refuse the same: agreement on a
    # mode the route does not accept is still that mode.
    my $different = _instruction( $main, tag => 'skill', id => 'skill658/page658', version => 'vstrict' );
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 strict skill: POST mode=edit with a different instruction through the /app fallback',
        request => { path => '/app/skill658/page658', method => 'POST',
            body => _form( mode => 'edit', probe658 => 1, instruction => $different ) } );
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 strict skill: POST mode=edit with a different instruction through the /skill route',
        request => { path => '/skill/skill658/page658', method => 'POST',
            body => _form( mode => 'edit', instruction => $different ) } );
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 strict skill: POST an autosave marker and mode=edit with a different instruction on the render route',
        request => { path => '/app/skill658/page658', method => 'POST',
            body => _form( dd_autosave => 1, mode => 'edit', instruction => $different ) } );
    is( _read_file($skill_file), $skill_text,
        '658 strict skill: the skill file is byte for byte unchanged after every refused edit' );
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 strict skill: POST query mode=edit over a modeless body',
        request => { path => '/app/skill658/page658', method => 'POST',
            query => 'mode=edit', body => 'probe658=1' } );
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 strict skill: POST query and body agreeing on mode=edit',
        request => { path => '/app/skill658/page658', method => 'POST',
            query => 'mode=edit', body => 'mode=edit' } );

    # The forward collapse, both orders. Query edit, source or
    # unknown over body render executes today, the body winning
    # the merge; query render over body edit or source discloses
    # what the query never named; an unknown in the body is the
    # one order that refuses today and must go on refusing. A
    # contradicted pair with no render anywhere refuses too, so
    # the judgement is the disagreement itself, never a denylist
    # of renders.
    for my $case (
        [ 'edit', 'render' ], [ 'source', 'render' ], [ 'bogus658', 'render' ],
        [ 'render', 'edit' ], [ 'render', 'source' ], [ 'render', 'bogus658' ],
        [ 'edit', 'source' ], [ 'bogus658', 'source' ],
      )
    {
        my ( $query_mode, $body_mode ) = @{$case};
        _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
            label => "658 strict forward: query mode=$query_mode over body mode=$body_mode to the skill page refused 400 before execution",
            request => { path => '/app/fwd658', method => 'POST',
                query => "mode=$query_mode", body => "mode=$body_mode&probe658=1" } );
    }
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 strict forward: a lone unknown body mode to the skill page refuses 400',
        request => { path => '/app/fwd658', method => 'POST', body => 'mode=bogus658' } );
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 strict forward: query mode=edit over body mode=render beside a different instruction',
        request => { path => '/app/fwd658', method => 'POST', query => 'mode=edit',
            body => _form( mode => 'render', instruction => $different ) } );
    is( _read_file($skill_file), $skill_text,
        '658 strict forward: the skill file is byte for byte unchanged after every contradiction' );

    # Agreement through the same forward, and the standing faces
    # the ruling leaves untouched, all in the open: source inert,
    # render once, the named editor whole, its designed Play
    # executing the typed page exactly once and writing nothing.
    _cell( $main, tag => 'skill', want => 0, status => 200, shape => 'source',
        label => '658 strict control forward: query and body agreeing on source still show source',
        request => { path => '/app/fwd658', method => 'POST',
            query => 'mode=source', body => 'mode=source' } );
    _cell( $main, tag => 'skill', want => 1, status => 200, shape => 'render',
        label => '658 strict control forward: query and body agreeing on render still render once',
        request => { path => '/app/fwd658', method => 'POST',
            query => 'mode=render', body => 'mode=render' } );
    _cell( $main, tag => 'skill', want => 0, status => 200, shape => 'editor',
        label => '658 strict control skill: the standing named editor still opens inert',
        request => { path => '/app/skill658/page658/edit', method => 'GET', query => 'probe658=1' } );
    _cell( $main, tag => 'skill', want => 0, status => 200, shape => 'source',
        label => '658 strict control skill: mode=source on the render route still shows source inert',
        request => { path => '/app/skill658/page658', method => 'GET', query => 'mode=source' } );
    my $typed = $skill_text;
    $typed =~ s/body658-skill/body658-typed/;
    _cell( $main, tag => 'skill', want => 1, status => 200, shape => 'render',
        marker => 'body658-typed',
        label => '658 strict control skill: the named editor designed Play still executes the typed page once',
        request => { path => '/app/skill658/page658/edit', method => 'POST',
            body => _form( mode => 'render', instruction => $typed ) } );
    is( _read_file($skill_file), $skill_text,
        '658 strict control skill: the skill file is byte for byte unchanged after the controls' );
}

# ----------------------------------------------------------------
# Amara round (Ryan rulings, 19 Dec 2026). The saved render
# route AS TODAY, pinned, never a limit accepted in prose: a
# mode on /app/pin658, direct, marked dd_render, duplicated,
# or through an internal bookmark forward, contradicted and
# the bookmark's own query included, renders the saved page
# exactly once today, and a top-of-dispatch or merge-level fix
# for the skill faces that silently changes any of that reds
# here. These are controls, probed live at 291004f42caad before
# they were written: every one renders A B T E once. The editor
# cell first proves the Play URL the dd_render navigation then
# follows, so the navigation is the real one, not a spelling
# this file invented.
# ----------------------------------------------------------------
{
    my $dashboards = File::Spec->catdir( $main->{home}, '.developer-dashboard', 'dashboards' );
    for my $forward (
        [ 'fwdsaved658',  "/app/pin658\n" ],
        [ 'fwdsavedq658', "/app/pin658?mode=edit\n" ],
      )
    {
        my $file = File::Spec->catfile( $dashboards, $forward->[0] );
        open my $ffh, '>', $file or die "write $file: $!";
        print {$ffh} $forward->[1];
        close $ffh or die "close $file: $!";
    }

    my $editor = _cell( $main, tag => 'saved', want => 0, status => 200, shape => 'editor',
        label => '658 saved today: the named editor, for its Play URL',
        request => { path => '/app/pin658/edit', method => 'GET' } );
    ok( index( $editor->[2], 'data-play-url="/app/pin658"' ) >= 0,
        '658 saved today: the editor Play button names /app/pin658, the dd_render navigation below is the real one' );

    for my $case (
        [ 'direct mode=edit', '/app/pin658', 'GET', 'mode=edit', undef ],
        [ 'direct mode=source', '/app/pin658', 'GET', 'mode=source', undef ],
        [ 'direct an unknown mode', '/app/pin658', 'GET', 'mode=bogus658', undef ],
        [ 'direct differing duplicates mode=render and mode=bogus658', '/app/pin658', 'GET', 'mode=render&mode=bogus658', undef ],
        [ 'direct POST body mode=edit, no instruction', '/app/pin658', 'POST', '', 'mode=edit' ],
        [ 'the dd_render Play navigation', '/app/pin658', 'GET', 'dd_render=1', undef ],
        [ 'the dd_render navigation carrying mode=edit', '/app/pin658', 'GET', 'dd_render=1&mode=edit', undef ],
        [ 'a bookmark forward, plain', '/app/fwdsaved658', 'GET', '', undef ],
        [ 'a bookmark forward carrying mode=edit', '/app/fwdsaved658', 'GET', 'mode=edit', undef ],
        [ 'a bookmark forward carrying an unknown mode', '/app/fwdsaved658', 'GET', 'mode=bogus658', undef ],
        [ 'a bookmark forward, query mode=edit over body mode=render', '/app/fwdsaved658', 'POST', 'mode=edit', 'mode=render' ],
        [ 'a bookmark forward, query mode=render over an unknown body mode', '/app/fwdsaved658', 'POST', 'mode=render', 'mode=bogus658' ],
        [ 'a bookmark forward, differing duplicates', '/app/fwdsaved658', 'GET', 'mode=edit&mode=bogus658', undef ],
        [ 'a bookmark whose own query says mode=edit, incoming mode=render', '/app/fwdsavedq658', 'GET', 'mode=render', undef ],
      )
    {
        my ( $name, $path, $method, $query, $body ) = @{$case};
        _cell( $main, tag => 'saved', want => 1, status => 200, shape => 'render',
            label => "658 saved today: $name renders the saved page once, not silently changed",
            request => { path => $path, method => $method,
                ( $query ne '' ? ( query => $query ) : () ),
                ( defined $body ? ( body => $body ) : () ) } );
    }
    _disk_like( $main, 'pin658', 'version658-vplay',
        '658 saved today: the saved page on disk is byte for byte the one standing version after every control' );
}

# ----------------------------------------------------------------
# The skill dd_play path, the real Play (Amara's fourth ground).
# The marked POST is a render-shaped matcher judged before the
# named edit and source routes, so the unmarked editor POST
# cells above never proved it. Probed live at 291004f42caad:
# marked render renders the typed page once, edit and autosave
# are the standing read-only 409, never 400, source shows the
# typed source inert, unknown and contradicted are 400 Invalid
# mode, and differing duplicates in the body collapse last-wins
# and execute, which Ryan's duplicate ruling below refuses.
# The bookmarks route query face stands as today beside them:
# dd_play is the /app matcher's marker, so a marked bookmarks
# POST is that route's ordinary render of the page on disk, the
# typed instruction not what is rendered.
# ----------------------------------------------------------------
{
    my $typed = $skill_text;
    $typed =~ s/body658-skill/body658-typed/;
    my $different = _instruction( $main, tag => 'skill', id => 'skill658/page658', version => 'vplaydiff' );

    my $editor = _cell( $main, tag => 'skill', want => 0, status => 200, shape => 'editor',
        label => '658 dd_play skill: the named editor, for its Play URL',
        request => { path => '/app/skill658/page658/edit', method => 'GET' } );
    ok( index( $editor->[2], 'data-play-url="/app/skill658/page658"' ) >= 0,
        '658 dd_play skill: the editor Play button names /app/skill658/page658, the marked POST below is the real Play' );

    _cell( $main, tag => 'skill', want => 1, status => 200, shape => 'render',
        marker => 'body658-typed',
        label => '658 dd_play skill: marked POST mode=render executes the typed page exactly once',
        request => { path => '/app/skill658/page658', method => 'POST', query => 'dd_play=1',
            body => _form( mode => 'render', instruction => $typed ) } );
    _cell( $main, tag => 'skill', want => 0, status => 409, shape => 'readonly_editor',
        version => 'vplaydiff',
        label => '658 dd_play skill: marked POST mode=edit is the editor standing at the read-only 409, never 400 or a plain line',
        request => { path => '/app/skill658/page658', method => 'POST', query => 'dd_play=1',
            body => _form( mode => 'edit', instruction => $different ) } );
    _cell( $main, tag => 'skill', want => 0, status => 409, shape => 'readonly',
        label => '658 dd_play skill: marked autosave is the read-only 409, never 400',
        request => { path => '/app/skill658/page658', method => 'POST', query => 'dd_play=1',
            body => _form( dd_autosave => 1, instruction => $different ) } );
    _cell( $main, tag => 'skill', want => 0, status => 409, shape => 'readonly',
        label => '658 dd_play skill: marked autosave carrying mode=render is still the 409, nothing executes',
        request => { path => '/app/skill658/page658', method => 'POST', query => 'dd_play=1',
            body => _form( dd_autosave => 1, mode => 'render', instruction => $different ) } );
    _cell( $main, tag => 'skill', want => 0, status => 200, shape => 'source',
        label => '658 dd_play skill: marked POST mode=source shows source inert',
        request => { path => '/app/skill658/page658', method => 'POST', query => 'dd_play=1',
            body => _form( mode => 'source', instruction => $skill_text ) } );
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 dd_play skill: marked POST an unknown mode refused 400 before anything',
        request => { path => '/app/skill658/page658', method => 'POST', query => 'dd_play=1',
            body => _form( mode => 'bogus658', instruction => $different ) } );
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 dd_play skill: marked POST query mode=edit over body mode=render refused 400',
        request => { path => '/app/skill658/page658', method => 'POST', query => 'dd_play=1&mode=edit',
            body => _form( mode => 'render', instruction => $typed ) } );
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 dd_play skill: marked POST query mode=render over body mode=edit refused 400, never the 409',
        request => { path => '/app/skill658/page658', method => 'POST', query => 'dd_play=1&mode=render',
            body => _form( mode => 'edit', instruction => $different ) } );
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 dd_play skill: marked POST differing body duplicates mode=edit and mode=render refused 400, last-wins reds',
        request => { path => '/app/skill658/page658', method => 'POST', query => 'dd_play=1',
            body => 'mode=edit&mode=render&instruction=' . uri_escape($typed) } );
    _cell( $main, tag => 'skill', want => 1, status => 200, shape => 'render',
        marker => 'body658-typed',
        label => '658 dd_play skill: marked POST identical duplicates mode=render twice is render, once',
        request => { path => '/app/skill658/page658', method => 'POST', query => 'dd_play=1',
            body => 'mode=render&mode=render&instruction=' . uri_escape($typed) } );
    my $bookmarks = _cell( $main, tag => 'skill', want => 1, status => 200, shape => 'render',
        label => '658 dd_play skill: the bookmarks route query face, dd_play=1 mode=render, renders the page on disk once',
        request => { path => '/skill/skill658/bookmarks/page658', method => 'POST', query => 'dd_play=1',
            body => _form( mode => 'render', instruction => $typed ) } );
    ok( index( $bookmarks->[2], 'body658-typed' ) < 0,
        '658 dd_play skill: and the bookmarks render is the disk page, never the typed instruction the marker does not name there' );
    is( _read_file($skill_file), $skill_text,
        '658 dd_play skill: the skill file is byte for byte unchanged after Play, 409s and refusals' );
}

# ----------------------------------------------------------------
# Duplicate modes (Ryan ruling, 19 Dec 2026, Amara's fifth
# ground): differing duplicate mode values in one string are a
# contradiction, 400 Invalid mode, nothing executes and nothing
# saves; identical duplicates are the accepted mode. Today the
# one parser is last-wins, probed live at 291004f42caad, so
# mode=edit beside mode=render executes on the selector and
# forward faces and a root instruction under differing
# duplicates is stored. The saved render route is the named
# exception above, as today in either spelling. Case and
# whitespace variants on the strict faces stand beside them:
# a variant is an unknown mode, 400, never a render or an
# editor in disguise. An empty duplicate beside a mode stays
# unpinned by name: empty names no mode in the standing
# contract, and no ruling says whether it contradicts one.
# ----------------------------------------------------------------
{
    for my $case (
        [ 'mode=edit and mode=render', "mode=edit&mode=render&token=$token" ],
        [ 'mode=render and mode=edit', "mode=render&mode=edit&token=$token" ],
        [ 'an unknown mode and mode=render', "mode=bogus658&mode=render&token=$token" ],
        [ 'mode=render and an unknown mode', "mode=render&mode=bogus658&token=$token" ],
      )
    {
        _cell( $main, tag => 'token', want => 0, status => 400, shape => 'invalid_mode',
            label => "658 duplicate token: $case->[0] refused 400, last-wins reds",
            request => { path => '/', method => 'GET', query => $case->[1] } );
    }
    _cell( $main, tag => 'token', want => 0, status => 200, shape => 'safe_render',
        label => '658 duplicate token: mode=render twice is render, exactly once',
        request => { path => '/', method => 'GET', query => "mode=render&mode=render&token=$token" } );
    _cell( $main, tag => 'token', want => 0, status => 200, shape => 'safe_source',
        label => '658 duplicate token: mode=source twice is source inert',
        request => { path => '/', method => 'GET', query => "mode=source&mode=source&token=$token" } );

    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 duplicate skill: direct query mode=source and mode=render refused 400',
        request => { path => '/app/skill658/page658', method => 'GET', query => 'mode=source&mode=render' } );
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 duplicate skill: direct query mode=render and mode=source refused 400, no source disclosed',
        request => { path => '/app/skill658/page658', method => 'GET', query => 'mode=render&mode=source' } );
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 duplicate skill: POST body mode=source and mode=render refused 400',
        request => { path => '/app/skill658/page658', method => 'POST', body => 'mode=source&mode=render' } );
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 duplicate skill: mode=edit twice on a render route is still edit, refused 400',
        request => { path => '/app/skill658/page658', method => 'GET', query => 'mode=edit&mode=edit' } );
    _cell( $main, tag => 'skill', want => 0, status => 200, shape => 'source',
        label => '658 duplicate skill: mode=source twice is source inert',
        request => { path => '/app/skill658/page658', method => 'GET', query => 'mode=source&mode=source' } );
    _cell( $main, tag => 'skill', want => 1, status => 200, shape => 'render',
        label => '658 duplicate skill: mode=render twice renders exactly once',
        request => { path => '/app/skill658/page658', method => 'GET', query => 'mode=render&mode=render' } );
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 contradicted skill direct: query mode=source over body mode=render refused 400',
        request => { path => '/app/skill658/page658', method => 'POST', query => 'mode=source', body => 'mode=render' } );

    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 duplicate forward: query mode=edit and mode=render to the skill page refused 400',
        request => { path => '/app/fwd658', method => 'GET', query => 'mode=edit&mode=render' } );
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 duplicate forward: POST body mode=source and mode=render refused 400',
        request => { path => '/app/fwd658', method => 'POST', body => 'mode=source&mode=render' } );
    _cell( $main, tag => 'skill', want => 1, status => 200, shape => 'render',
        label => '658 duplicate forward: mode=render twice renders exactly once',
        request => { path => '/app/fwd658', method => 'GET', query => 'mode=render&mode=render' } );
    _cell( $main, tag => 'skill', want => 0, status => 200, shape => 'source',
        label => '658 duplicate forward: mode=source twice shows source inert',
        request => { path => '/app/fwd658', method => 'GET', query => 'mode=source&mode=source' } );

    _cell( $main, tag => 'root', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 duplicate root: instruction POST body mode=edit and mode=render refused 400, nothing saved',
        request => { path => '/', method => 'POST',
            body => 'mode=edit&mode=render&instruction='
              . uri_escape( _instruction( $main, tag => 'root', id => 'root658', version => 'vdup' ) ) } );
    _disk_like( $main, 'root658', 'version658-vdefault',
        '658 duplicate root: the refused duplicates stored nothing, the standing page byte for byte' );
    # Seam A beside B: identical duplicates are an array to a
    # raw params read, so a redirect judged on raw mode silently
    # never fires and renders in place. The judged mode is
    # render, and the landing stands exactly as a single mode.
    _redirect_and_landing( $main, tag => 'root',
        location => '/app/root658?dd_render=1',
        version => 'vrootbodydup',
        label => '658 duplicate root: instruction POST mode=render twice redirects on the judged mode',
        request => { path => '/', method => 'POST',
            body => 'mode=render&mode=render&instruction='
              . uri_escape( _instruction( $main, tag => 'root', id => 'root658', version => 'vrootbodydup' ) ) } );

    for my $case (
        [ 'skill mode=EDIT', '/app/skill658/page658', 'mode=EDIT' ],
        [ 'skill edit with a trailing space', '/app/skill658/page658', 'mode=edit%20' ],
        [ 'skill mode=Source', '/app/skill658/page658', 'mode=Source' ],
        [ 'skill render with a leading space', '/app/skill658/page658', 'mode=%20render' ],
        [ 'the bookmarks route mode=EDIT', '/skill/skill658/bookmarks/page658', 'mode=EDIT' ],
        [ 'the forward mode=EDIT', '/app/fwd658', 'mode=EDIT' ],
        [ 'the forward source with a trailing space', '/app/fwd658', 'mode=source%20' ],
      )
    {
        _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
            label => "658 strict spelling: $case->[0] is an unknown mode, 400 Invalid mode",
            request => { path => $case->[1], method => 'GET', query => $case->[2] } );
    }
    is( _read_file($skill_file), $skill_text,
        '658 duplicate skill: the skill file is byte for byte unchanged after every duplicate and spelling' );
}

# ----------------------------------------------------------------
# AC2: a hanging page's editor opens bounded. A separate home,
# a bounded child per cell, a healthy premise first. The hang
# appends H before it loops, so a cell that somehow answered
# by executing the page still reds on the counter, and today
# the bound kills the child and the cell reds in words.
# ----------------------------------------------------------------
{
    my $ctx = _make_home();

    # The child: the real app over the named home, one request,
    # the answer written to a file. Its own streams go to a log
    # so nothing it prints can reach this file's TAP, and the
    # product modules load only after the redirect stands.
    my $child = File::Spec->catfile( $ctx->{home}, 'child658.pl' );
    open my $cfh, '>', $child or die "write $child: $!";
    print {$cfh} <<'CHILD';
use strict;
use warnings;
my ( $home, $path, $query, $out, $log ) = @ARGV;
open STDOUT, '>', $log or die "log: $!";
open STDERR, '>&', \*STDOUT or die "log: $!";
$ENV{HOME}        = $home;
$ENV{USERPROFILE} = $home;
chdir $home or die "chdir: $!";
require Developer::Dashboard::Auth;
require Developer::Dashboard::Config;
require Developer::Dashboard::FileRegistry;
require Developer::Dashboard::PageStore;
require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::SessionStore;
require Developer::Dashboard::Web::App;
my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
my $files  = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store  = Developer::Dashboard::PageStore->new( paths => $paths );
my $config = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $app    = Developer::Dashboard::Web::App->new(
    auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
    config   => $config,
    pages    => $store,
    sessions => Developer::Dashboard::SessionStore->new( paths => $paths ),
);
my $r = $app->handle(
    path        => $path,
    ( $query ne '' ? ( query => $query ) : () ),
    method      => 'GET',
    remote_addr => '127.0.0.1',
    headers     => { host => '127.0.0.1' },
);
my $body = $r->[2] // '';
if ( ref($body) eq 'HASH' && ref( $body->{stream} ) eq 'CODE' ) {
    my $drained = '';
    $body->{stream}->( sub { $drained .= $_[0] if defined $_[0] } );
    $body = $drained;
}
open my $fh, '>', $out or die "out: $!";
print {$fh} $r->[0] . "\n" . ( $r->[1] // '' ) . "\n" . $body;
close $fh or die "out: $!";
CHILD
    close $cfh or die "close $child: $!";

    # lib before blib in the child, exactly as this file loads
    # them, joined with the platform separator and the leg's
    # own PERL5LIB kept behind them.
    my $sep_char = $Config::Config{path_sep} || ':';
    my $perl5lib = join $sep_char,
      grep { defined && $_ ne '' }
      ( "$Bin/../lib", "$Bin/../blib/lib", "$Bin/../blib/arch", $ENV{PERL5LIB} );

    my $run_child = sub {
        my ( $name, $path, $query, $seconds ) = @_;
        my $out = File::Spec->catfile( $ctx->{home}, "out658-$name.txt" );
        my $log = File::Spec->catfile( $ctx->{home}, "log658-$name.txt" );
        local $ENV{PERL5LIB} = $perl5lib;
        my $result = run_bounded(
            command => [ $^X, $child, $ctx->{home}, $path, $query // '', $out, $log ],
            seconds => $seconds || 30,
            label   => "issue 658 child $name",
        );
        my $text = _read_file($out);
        my ( $status, $type, $body ) = split /\n/, $text, 3;
        return ( $result, [ $status // 0, $type // '', $body // '' ], _read_file($log) );
    };

    # Healthy premise, before any hanging page stands in the
    # home: the child starts, loads the real app and opens a
    # plain editor well inside the bound.
    $ctx->{store}->save_page(
        Developer::Dashboard::PageDocument->from_instruction(
            "TITLE: Plain658\n$sep\nBOOKMARK: plain658\n$sep\nHTML: <p>body658-plain</p>\n" ) );
    {
        my ( $result, $r, $log ) = $run_child->( 'healthy', '/app/plain658/edit', '' );
        is( $result->{timed_out}, 0,
            '658 AC2 premise: the bounded child opens a healthy editor inside 30 seconds' )
          or diag $result->{message} . " log: $log";
        is( $r->[0], 200, '658 AC2 premise: the healthy editor answers 200' ) or diag $log;
        ok( index( $r->[2], 'name="instruction"' ) >= 0 && index( $r->[2], 'body658-plain' ) >= 0,
            '658 AC2 premise: and it is the plain page editor whole' );
    }

    my $hang_counter = sub { _spelled( _counter_file( $ctx, $_[0] ) ) };
    my $loop = sub {
        my ($tag) = @_;
        my $counter = $hang_counter->($tag);
        return "open my \$h658, '>>', '$counter'; print \$h658 'H'; close \$h658; while (1) { sleep 1 }";
    };

    # Hanging CODE, hanging template with no CODE at all, and a
    # hanging skill page. The template cell is the one a
    # CODE-only skip fails.
    $ctx->{store}->save_page(
        Developer::Dashboard::PageDocument->from_instruction(
            "TITLE: Hang658 code\n$sep\nBOOKMARK: hangcode658\n$sep\n"
              . "HTML: <p>body658-hangcode</p>\n$sep\nCODE1: " . $loop->('hangcode') . "\n" ) );
    $ctx->{store}->save_page(
        Developer::Dashboard::PageDocument->from_instruction(
            "TITLE: Hang658 template\n$sep\nBOOKMARK: hangtt658\n$sep\n"
              . "HTML: <p>body658-hangtt</p>[% PERL %] " . $loop->('hangtt') . " [% END %]\n" ) );
    my $dir = File::Spec->catdir( $ctx->{home}, '.developer-dashboard', 'skills', 'hang658', 'dashboards' );
    make_path($dir);
    my $hang_skill = File::Spec->catfile( $dir, 'page658' );
    open my $hfh, '>', $hang_skill or die "write $hang_skill: $!";
    print {$hfh} "TITLE: Hang658 skill\n$sep\nBOOKMARK: hang658/page658\n$sep\n"
      . "HTML: <p>body658-hangskill</p>\n$sep\nCODE1: " . $loop->('hangskill') . "\n";
    close $hfh or die "close $hang_skill: $!";

    for my $case (
        [ 'hangcode', 'a hanging CODE page editor', '/app/hangcode658/edit', '', 'editor', 'body658-hangcode', '/app/hangcode658' ],
        [ 'hangtt', 'a hanging template page editor, no CODE anywhere', '/app/hangtt658/edit', '', 'editor', 'body658-hangtt', '/app/hangtt658' ],
        [ 'hangskill', 'a hanging skill page mode=source', '/app/hang658/page658', 'mode=source', 'source', 'body658-hangskill', '/app/hang658/page658' ],
      )
    {
        my ( $tag, $name, $path, $query, $shape, $marker, $render_path ) = @{$case};
        # The load-bearing premise (Amara's first ground), in its
        # own bounded child before the inert cell is believed:
        # rendering this very fixture appends the hang letter
        # once and then outlives a 15 second bound, so the loop
        # stands in the page, compiles, runs and hangs. A dropped
        # section, a syntax error or a loop that returns reds
        # here by name, never greens the editor below.
        {
            my $before = _counts( $ctx, $tag );
            my ( $result, undef, $log ) = $run_child->( "$tag-render", $render_path, '', 15 );
            is( $result->{timed_out}, 1,
                "658 AC2 premise: rendering $name fixture really hangs, killed at its 15 second bound" )
              or diag $result->{message} . " log: $log";
            is_deeply( _delta( $before, _counts( $ctx, $tag ) ),
                { A => 0, B => 0, T => 0, E => 0, H => 1 },
                "658 AC2 premise: and the hang letter moved exactly once on the way into the loop" );
        }
        my $before = _counts( $ctx, $tag );
        my ( $result, $r, $log ) = $run_child->( $tag, $path, $query );
        my $delta = _delta( $before, _counts( $ctx, $tag ) );
        is( $result->{timed_out}, 0,
            "658 AC2: $name opens bounded, the 30 second child is never killed" )
          or diag $result->{message};
        is( $r->[0], 200, "658 AC2: $name answers 200" ) or diag $log;
        ok( $shape{$shape}->( $r, $tag, $marker ),
            "658 AC2: $name is the $shape shape whole, the hanging text shown and never run" )
          or diag "type $r->[1], body starts: " . substr( $r->[2], 0, 200 );
        is_deeply( $delta, { A => 0, B => 0, T => 0, E => 0, H => 0 },
            "658 AC2: $name executed nothing on the way, the hang letter never moved" );
    }
}

# ----------------------------------------------------------------
# No-editor, last, because it is a configuration change. The
# standing refusals stay refusals and inert; the token unknown
# mode must refuse WITHOUT executing first, which today it
# does not; and skill mode=source answers 403 exactly as the
# source route does, on each named entry point, so AC3 opens no
# disclosure face. Render still executes once throughout.
# ----------------------------------------------------------------
{
    $main->{config}->save_global_web_settings( no_editor => 1 );

    _cell( $main, tag => 'saved', want => 0, status => 403, shape => 'refusal',
        label => '658 no-editor saved: editor GET',
        request => { path => '/app/pin658/edit', method => 'GET' } );
    _cell( $main, tag => 'saved', want => 0, status => 403, shape => 'refusal',
        label => '658 no-editor saved: source GET',
        request => { path => '/app/pin658/source', method => 'GET' } );
    _cell( $main, tag => 'token', want => 0, status => 403, shape => 'refusal',
        label => '658 no-editor token: mode=source',
        request => { path => '/', method => 'GET', query => "mode=source&token=$token" } );
    _cell( $main, tag => 'token', want => 0, status => '4xx', shape => 'refusal',
        label => '658 no-editor token: an unknown mode refuses before anything executes',
        request => { path => '/', method => 'GET', query => "mode=bogus658&token=$token" } );

    for my $case (
        [ 'the /app fallback', '/app/skill658/page658', 'mode=source' ],
        [ 'the dd_render navigation', '/app/skill658/page658', 'dd_render=1&mode=source' ],
        [ 'the /skill route', '/skill/skill658/page658', 'mode=source' ],
        [ 'the source route itself', '/app/skill658/page658/source', '' ],
        [ 'the /skill bookmarks route', '/skill/skill658/bookmarks/page658', 'mode=source' ],
        [ 'an internal bookmark forward', '/app/fwd658', 'mode=source' ],
      )
    {
        my ( $name, $path, $query ) = @{$case};
        _cell( $main, tag => 'skill', want => 0, status => 403, shape => 'refusal',
            label => "658 no-editor skill: mode=source through $name is 403 exactly as source",
            request => { path => $path, method => 'GET', ( $query ne '' ? ( query => $query ) : () ) } );
    }

    # STRICT under no-editor, ordering judged from the code, not
    # wished: on a render route the mode judgement stands BEFORE
    # the no-editor answer - an unknown mode there is already
    # 400 Invalid mode, never 403, the 403 being the page
    # response's answer to a mode the route accepted (source).
    # Edit, a mode this route does not accept at all, therefore
    # refuses 400 under no-editor exactly as it does with the
    # editor on; source keeps its 403 above, and the NAMED
    # editor keeps its 403, its route judging no-editor first.
    # A forward contradiction refuses the same, so no-editor
    # cannot be the configuration the collapse executes under.
    for my $case (
        [ 'the /app fallback', '/app/skill658/page658', 'mode=edit' ],
        [ 'the dd_render navigation', '/app/skill658/page658', 'dd_render=1&mode=edit' ],
        [ 'the /skill route', '/skill/skill658/page658', 'mode=edit' ],
        [ 'the /skill bookmarks route', '/skill/skill658/bookmarks/page658', 'mode=edit' ],
        [ 'an internal bookmark forward', '/app/fwd658', 'mode=edit' ],
      )
    {
        my ( $name, $path, $query ) = @{$case};
        _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
            label => "658 strict no-editor skill: mode=edit through $name is 400 Invalid mode, the mode judged before no-editor",
            request => { path => $path, method => 'GET', query => $query } );
    }
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 strict no-editor forward: query mode=edit over body mode=render refused before execution',
        request => { path => '/app/fwd658', method => 'POST',
            query => 'mode=edit', body => 'mode=render' } );

    # The whole no-editor ordering (Ryan ruling, 19 Dec 2026,
    # Amara's third and fourth grounds), probed live at
    # 291004f42caad before a cell was written. An accepted mode
    # under no-editor is 403; an invalid, contradicted, unknown
    # or differing-duplicate mode is 400 Invalid mode FIRST,
    # before no-editor, nothing executing and nothing saving;
    # the standing read-only skill 409s are editor-enabled only
    # (Ryan ruling, 19 Dec 2026): under no-editor those accepted
    # faces answer 403, never 409 and never 400. Today the render faces already judge the mode
    # first, but every instruction POST face answers no-editor
    # before it reads the mode or the read-only page, so the
    # unknown and contradicted cells below answer 403 today
    # and red for exactly that ordering, named in the open. The
    # saved render route stands as today under no-editor too, at
    # the end, so the ordering fix cannot take it with it.
    {
        my $typed = $skill_text;
        $typed =~ s/body658-skill/body658-typed/;
        my $skill_diff = _instruction( $main, tag => 'skill', id => 'skill658/page658', version => 'vnediff' );
        my $saved_diff = _instruction( $main, tag => 'saved', id => 'pin658', version => 'vnediff' );
        my $root_diff  = _instruction( $main, tag => 'root',  id => 'root658', version => 'vnediff' );

        _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
            label => '658 no-editor skill: an unknown mode direct is 400, before no-editor',
            request => { path => '/app/skill658/page658', method => 'GET', query => 'mode=bogus658' } );
        _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
            label => '658 no-editor skill: contradicted direct, query source over body render, 400 first',
            request => { path => '/app/skill658/page658', method => 'POST', query => 'mode=source', body => 'mode=render' } );
        _cell( $main, tag => 'skill', want => 0, status => 403, shape => 'refusal',
            label => '658 no-editor skill: the named editor GET is 403',
            request => { path => '/app/skill658/page658/edit', method => 'GET' } );
        _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
            label => '658 no-editor skill: differing duplicates mode=source and mode=render, 400 first',
            request => { path => '/app/skill658/page658', method => 'GET', query => 'mode=source&mode=render' } );
        _cell( $main, tag => 'token', want => 0, status => 400, shape => 'invalid_mode',
            label => '658 no-editor token: differing duplicates mode=edit and mode=render, 400 first',
            request => { path => '/', method => 'GET', query => "mode=edit&mode=render&token=$token" } );

        # Accepted modes on POST faces: 403, disk judged below.
        _cell( $main, tag => 'skill', want => 0, status => 403, shape => 'refusal',
            label => '658 no-editor skill: source in a POST body on the render route is 403',
            request => { path => '/app/skill658/page658', method => 'POST', body => 'mode=source' } );
        _cell( $main, tag => 'skill', want => 0, status => 403, shape => 'refusal',
            label => '658 no-editor skill: the named source route POST is 403',
            request => { path => '/app/skill658/page658/source', method => 'POST', body => 'probe658=1' } );
        _cell( $main, tag => 'skill', want => 0, status => 403, shape => 'refusal',
            label => '658 no-editor skill: editor POST mode=source with a different instruction is 403',
            request => { path => '/app/skill658/page658/edit', method => 'POST',
                body => _form( mode => 'source', instruction => $skill_diff ) } );
        _cell( $main, tag => 'skill', want => 0, status => 403, shape => 'refusal',
            label => '658 no-editor skill: unmarked editor POST mode=render of the typed page is 403, no Play',
            request => { path => '/app/skill658/page658/edit', method => 'POST',
                body => _form( mode => 'render', instruction => $typed ) } );
        _cell( $main, tag => 'saved', want => 0, status => 403, shape => 'refusal',
            label => '658 no-editor saved: a blur autosave with a different instruction is 403',
            request => { path => '/app/pin658/edit', method => 'POST',
                body => _form( dd_autosave => 1, instruction => $saved_diff ) } );
        _cell( $main, tag => 'saved', want => 0, status => 403, shape => 'refusal',
            label => '658 no-editor saved: editor POST mode=edit with a different instruction is 403',
            request => { path => '/app/pin658/edit', method => 'POST',
                body => _form( mode => 'edit', instruction => $saved_diff ) } );
        _cell( $main, tag => 'root', want => 0, status => 403, shape => 'refusal',
            label => '658 no-editor root: instruction POST mode=edit with a different instruction is 403',
            request => { path => '/', method => 'POST',
                body => _form( mode => 'edit', instruction => $root_diff ) } );

        # Invalid first on the instruction faces, 403 today.
        _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
            label => '658 no-editor skill: editor POST an unknown mode with an instruction, 400 before no-editor',
            request => { path => '/app/skill658/page658/edit', method => 'POST',
                body => _form( mode => 'bogus658', instruction => $skill_diff ) } );
        _cell( $main, tag => 'saved', want => 0, status => 400, shape => 'invalid_mode',
            label => '658 no-editor saved: editor POST an unknown mode with an instruction, 400 before no-editor',
            request => { path => '/app/pin658/edit', method => 'POST',
                body => _form( mode => 'bogus658', instruction => $saved_diff ) } );
        _cell( $main, tag => 'root', want => 0, status => 400, shape => 'invalid_mode',
            label => '658 no-editor root: instruction POST an unknown mode, 400 before no-editor',
            request => { path => '/', method => 'POST',
                body => _form( mode => 'bogus658', instruction => $root_diff ) } );
        _cell( $main, tag => 'root', want => 0, status => 400, shape => 'invalid_mode',
            label => '658 no-editor root: instruction POST contradicted, query edit over body render, 400 first',
            request => { path => '/', method => 'POST', query => 'mode=edit',
                body => _form( mode => 'render', instruction => $root_diff ) } );

        # Read-only 409 is editor-enabled only: 403 here.
        _cell( $main, tag => 'skill', want => 0, status => 403, shape => 'refusal',
            label => '658 no-editor skill: a blur autosave is 403, the 409 editor-enabled only',
            request => { path => '/app/skill658/page658/edit', method => 'POST',
                body => _form( dd_autosave => 1, instruction => $skill_diff ) } );
        _cell( $main, tag => 'skill', want => 0, status => 403, shape => 'refusal',
            label => '658 no-editor skill: editor POST mode=edit is 403, the 409 editor-enabled only',
            request => { path => '/app/skill658/page658/edit', method => 'POST',
                body => _form( mode => 'edit', instruction => $skill_diff ) } );

        # dd_play under no-editor, the same ordering whole.
        _cell( $main, tag => 'skill', want => 0, status => 403, shape => 'refusal',
            label => '658 no-editor dd_play skill: marked render of the typed page is 403, no Play',
            request => { path => '/app/skill658/page658', method => 'POST', query => 'dd_play=1',
                body => _form( mode => 'render', instruction => $typed ) } );
        _cell( $main, tag => 'skill', want => 0, status => 403, shape => 'refusal',
            label => '658 no-editor dd_play skill: marked mode=edit is 403, the 409 editor-enabled only',
            request => { path => '/app/skill658/page658', method => 'POST', query => 'dd_play=1',
                body => _form( mode => 'edit', instruction => $skill_diff ) } );
        _cell( $main, tag => 'skill', want => 0, status => 403, shape => 'refusal',
            label => '658 no-editor dd_play skill: marked autosave is 403, the 409 editor-enabled only',
            request => { path => '/app/skill658/page658', method => 'POST', query => 'dd_play=1',
                body => _form( dd_autosave => 1, instruction => $skill_diff ) } );
        _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
            label => '658 no-editor dd_play skill: marked contradicted, query edit over body render, 400 first',
            request => { path => '/app/skill658/page658', method => 'POST', query => 'dd_play=1&mode=edit',
                body => _form( mode => 'render', instruction => $typed ) } );
        _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
            label => '658 no-editor dd_play skill: marked unknown mode, 400 before no-editor',
            request => { path => '/app/skill658/page658', method => 'POST', query => 'dd_play=1',
                body => _form( mode => 'bogus658', instruction => $skill_diff ) } );

        # Saved as today under no-editor: the ordering fix must
        # not silently change the saved render route either.
        _cell( $main, tag => 'saved', want => 1, status => 200, shape => 'render',
            label => '658 no-editor saved today: direct mode=edit renders once',
            request => { path => '/app/pin658', method => 'GET', query => 'mode=edit' } );
        _cell( $main, tag => 'saved', want => 1, status => 200, shape => 'render',
            label => '658 no-editor saved today: direct an unknown mode renders once',
            request => { path => '/app/pin658', method => 'GET', query => 'mode=bogus658' } );
        _cell( $main, tag => 'saved', want => 1, status => 200, shape => 'render',
            label => '658 no-editor saved today: a bookmark forward contradiction renders once',
            request => { path => '/app/fwdsaved658', method => 'POST', query => 'mode=edit', body => 'mode=render' } );

        _disk_like( $main, 'pin658', 'version658-vplay',
            '658 no-editor saved: the disk is byte for byte unchanged after autosave, instruction and refusals' );
        _disk_like( $main, 'root658', 'version658-vrootbodydup',
            '658 no-editor root: the disk is byte for byte unchanged after every instruction POST' );
        is( _read_file($skill_file), $skill_text,
            '658 no-editor skill: the skill file is byte for byte unchanged after source, autosave, Play and refusals' );
    }

    _cell( $main, tag => 'saved', want => 1, status => 200, shape => 'render',
        label => '658 no-editor saved: render still',
        request => { path => '/app/pin658', method => 'GET' } );
    _cell( $main, tag => 'skill', want => 1, status => 200, shape => 'render',
        label => '658 no-editor skill: render still',
        request => { path => '/app/skill658/page658', method => 'GET' } );

    $main->{config}->save_global_web_settings( no_editor => 0 );

    # And the room back as it was: the editor opens inert and
    # the render after every refusal above still executes the
    # same fixture once, so nothing in this file greened on a
    # page that had quietly stopped working.
    _cell( $main, tag => 'saved', want => 0, status => 200, shape => 'editor',
        label => '658 final saved: editor GET with the editor back on',
        request => { path => '/app/pin658/edit', method => 'GET' } );
    _cell( $main, tag => 'saved', want => 1, status => 200, shape => 'render',
        label => '658 final saved: render again',
        request => { path => '/app/pin658', method => 'GET' } );
    _cell( $main, tag => 'skill', want => 0, status => 200, shape => 'source',
        label => '658 final skill: mode=source with the editor back on shows source',
        request => { path => '/app/skill658/page658', method => 'GET', query => 'mode=source' } );
}

# ----------------------------------------------------------------
# 651 composition seam (master a93b6612b0f8, Ryan ruling
# 19 Dec 2026). 651 merged direct Play landings and the refused
# editor standing while this branch judged the mode first; the
# three seats both rewrote are pinned here and in the trued
# cells above, test-only before any composition. A: no raw mode
# survives - identical duplicates and a query and body that
# agree read the judged mode, never an array or whichever string
# a raw read reaches first. B: root saved Play is 303 with the
# counter +0 and the landing GET +1, trued in place above. C:
# 651 wins an explicit skill edit, editor standing typed whole
# at 409, counter +0, disk unchanged, read-only words; 658
# no-leak stands for the autosave plain 409 and every 400,
# differing and contradicted skill modes already pinned above.
# D: the rename mode faces 658 never staged. The editor is back
# on, pin658 stands at vplay, root658 at vrootbodydup and the skill
# file whole, each fixture already executed on real renders, so
# no cell here can green on a page that never worked.
# ----------------------------------------------------------------
{
    # Iris ground: fresh versions the disk never held, judged
    # on the landing, so redirect-without-storing reds.
    _redirect_and_landing( $main, tag => 'root', version => 'vrootquerydup',
        location => '/app/root658?dd_render=1',
        label => '658 seam A root: query mode=render twice beside the instruction redirects on the judged mode',
        request => { path => '/', method => 'POST', query => 'mode=render&mode=render',
            body => _form( instruction => _instruction( $main, tag => 'root', id => 'root658', version => 'vrootquerydup' ) ) } );
    _redirect_and_landing( $main, tag => 'root', version => 'vrootagree',
        location => '/app/root658?dd_render=1',
        label => '658 seam A root: query and body agreeing mode=render redirects, never a raw-string render in place',
        request => { path => '/', method => 'POST', query => 'mode=render',
            body => _form( mode => 'render', instruction => _instruction( $main, tag => 'root', id => 'root658', version => 'vrootagree' ) ) } );

    # C, the skill shapes the raw edit read would miss. An array
    # of identical edits is edit; a query and body that agree on
    # edit is edit; no mode is the standing edit default, which
    # merged 651 also answers standing. Each typed version is
    # one the disk never held, so the disk page re-shown in place
    # of the typed text reds. An autosave carrying edit stays the
    # plain no-leak 409: the machine refusal wins its own face.
    for my $case (
        [ 'identical duplicates mode=edit twice', 'vskilldup', undef,
          sub { 'mode=edit&mode=edit&instruction=' . uri_escape( $_[0] ) } ],
        [ 'query and body agreeing mode=edit', 'vskillagree', 'mode=edit',
          sub { _form( mode => 'edit', instruction => $_[0] ) } ],
        [ 'no mode at all, the edit default', 'vskilldefault', undef,
          sub { _form( instruction => $_[0] ) } ],
      )
    {
        my ( $name, $version, $query, $body ) = @{$case};
        _cell( $main, tag => 'skill', want => 0, status => 409, shape => 'readonly_editor',
            version => $version,
            label => "658 seam C skill: editor POST $name is the editor standing typed whole at 409",
            request => { path => '/app/skill658/page658/edit', method => 'POST',
                ( defined $query ? ( query => $query ) : () ),
                body => $body->( _instruction( $main, tag => 'skill', id => 'skill658/page658', version => $version ) ) } );
    }
    _cell( $main, tag => 'skill', want => 0, status => 409, shape => 'readonly',
        label => '658 seam C skill: an autosave carrying mode=edit is still the plain no-leak 409, no editor handed to a machine',
        request => { path => '/app/skill658/page658/edit', method => 'POST',
            body => _form( dd_autosave => 1, mode => 'edit',
                instruction => _instruction( $main, tag => 'skill', id => 'skill658/page658', version => 'vskillauto' ) ) } );
    is( _read_file($skill_file), $skill_text,
        '658 seam C skill: the skill file is byte for byte unchanged after every editor-standing 409 and the autosave' );

    # D, rename. A direct Play rename saves under the typed
    # BOOKMARK and lands there, the old page standing whole; the
    # marked dd_play POST is the real Play, the unmarked editor
    # beside it. A contradicted, unknown or differing-duplicate
    # rename is 400 Invalid mode first, nothing saved under
    # either id and nothing executed. A rename Save is no
    # redirect: the editor answers in place, inert.
    my $rename = sub { _instruction( $main, tag => 'saved', id => 'rename658', version => $_[0] ) };
    _redirect_and_landing( $main, tag => 'saved',
        location => '/app/rename658?dd_render=1',
        version => 'vrename',
        label => '658 seam D rename: marked dd_play Play renaming pin658 lands where it was written',
        request => { path => '/app/pin658', method => 'POST', query => 'dd_play=1',
            body => _form( mode => 'render', instruction => $rename->('vrename') ) } );
    _disk_like( $main, 'rename658', 'version658-vrename',
        '658 seam D rename: the renamed page on disk is the typed instruction whole' );
    _redirect_and_landing( $main, tag => 'saved',
        location => '/app/rename658?dd_render=1',
        version => 'vrenamedup',
        label => '658 seam D rename: editor POST mode=render twice redirects on the judged mode, an array never renders at the old URL',
        request => { path => '/app/pin658/edit', method => 'POST',
            body => 'mode=render&mode=render&instruction=' . uri_escape( $rename->('vrenamedup') ) } );
    _redirect_and_landing( $main, tag => 'saved',
        location => '/app/rename658?dd_render=1',
        version => 'vrenameagree',
        label => '658 seam D rename: marked Play, query and body agreeing mode=render, lands at the new id',
        request => { path => '/app/pin658', method => 'POST', query => 'dd_play=1&mode=render',
            body => _form( mode => 'render', instruction => $rename->('vrenameagree') ) } );
    _cell( $main, tag => 'saved', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 seam D rename: contradicted, query mode=edit over body mode=render, 400 first and nothing saved',
        request => { path => '/app/pin658/edit', method => 'POST', query => 'mode=edit',
            body => _form( mode => 'render', instruction => $rename->('vrenamebad') ) } );
    _cell( $main, tag => 'saved', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 seam D rename: an unknown mode, 400 first and nothing saved',
        request => { path => '/app/pin658/edit', method => 'POST',
            body => _form( mode => 'bogus658', instruction => $rename->('vrenamebogus') ) } );
    _cell( $main, tag => 'saved', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 seam D rename: differing duplicates mode=edit and mode=render, 400 first, last-wins reds',
        request => { path => '/app/pin658/edit', method => 'POST',
            body => 'mode=edit&mode=render&instruction=' . uri_escape( $rename->('vrenamediff') ) } );
    _disk_like( $main, 'rename658', 'version658-vrenameagree',
        '658 seam D rename: every refused rename stored nothing, the standing renamed page byte for byte' );
    _cell( $main, tag => 'saved', want => 0, status => 200, shape => 'editor',
        version => 'vrenamesave',
        label => '658 seam D rename: a rename Save mode=edit answers the editor in place, no redirect and nothing executed',
        request => { path => '/app/pin658/edit', method => 'POST',
            body => _form( mode => 'edit', instruction => $rename->('vrenamesave') ) } );
    _disk_like( $main, 'rename658', 'version658-vrenamesave',
        '658 seam D rename: the Save stored the typed instruction under the new id whole' );
    _disk_like( $main, 'pin658', 'version658-vplay',
        '658 seam D rename: the old page stands byte for byte after every rename, refusal and Save' );
}

# ----------------------------------------------------------------
# Hostile Fault 1 (19 Dec 2026, at 571d9c3f8): the duplicate
# mode array leak. The one parser now keeps duplicate mode keys
# whole, an array, for the mode judgement, and prepare and the
# forward collapse it to the last value - but Ajax is designed
# execution OUTSIDE any mode judgement, and its boundaries were
# never collapsed: a handler reached with mode=one&mode=two
# reads QUERY_STRING mode=ARRAY(0x...), a params JSON whose
# mode is a JSON array, and params() holding an array where a
# string stood before this issue. Ajax must stand as today,
# exactly as the saved render does above: it executes, it
# refuses nothing for a mode it never reads (the values here
# are one and two, no mode at all), and every parameter it
# hands the handler is the last-wins string. The handler is a
# real saved .pl in the dashboards ajax tree, a real skill one
# under the skill already standing, and the transient token
# code block beside them; each prints its own marker, its
# QUERY_STRING, its params JSON and params() itself, so the
# marker proves the handler really ran and no cell can green
# on a refusal, a 404 or a blank stream. Saved and skill
# markers differ, so the skill cells cannot pass on the saved
# fallback. Controls in the same run: a single mode, duplicate
# x last-wins, and a query and body mode that disagree, the
# body winning whole as it always has.
# ----------------------------------------------------------------
{
    # The handler child loads the product by PERL5LIB alone, and
    # this file has chdir-ed into its fresh home: absolute paths
    # to the very lib the parent loaded, never a relative blib a
    # leg may or may not have put in the environment.
    local $ENV{PERL5LIB} = join $Config::Config{path_sep},
      ( map { File::Spec->rel2abs( File::Spec->catdir( $Bin, '..', @{$_} ) ) }
          [ 'lib' ], [ 'blib', 'lib' ], [ 'blib', 'arch' ] ),
      ( defined $ENV{PERL5LIB} && $ENV{PERL5LIB} ne '' ? $ENV{PERL5LIB} : () );

    my $echo = <<'PERL';
my $show = sub {
    my ($value) = @_;
    return ( ref($value) || 'scalar' ) . ':'
      . ( ref($value) eq 'ARRAY' ? join( ',', @{$value} ) : ( $value // '' ) );
};
print "MARKER658\n";
print 'QS=[' . ( $ENV{QUERY_STRING} // '' ) . "]\n";
print 'PJ=[' . ( $ENV{DEVELOPER_DASHBOARD_AJAX_PARAMS} // '' ) . "]\n";
print 'PM=[' . ( exists params()->{mode} ? $show->( params()->{mode} ) : 'absent' ) . "]\n";
print 'PX=[' . $show->( params()->{x} ) . "]\n";
print 'PO=[' . ( exists params()->{dd_ordering} ? $show->( params()->{dd_ordering} ) : 'absent' ) . "]\n";
PERL
    for my $case (
        [ 'echo658-saved-ran',
          File::Spec->catdir( $main->{home}, '.developer-dashboard', 'dashboards', 'ajax' ) ],
        [ 'echo658-skill-ran',
          File::Spec->catdir( $main->{home}, '.developer-dashboard', 'skills', 'skill658', 'dashboards', 'ajax' ) ],
      )
    {
        my ( $marker, $dir ) = @{$case};
        make_path($dir);
        my $file = File::Spec->catfile( $dir, 'echo658.pl' );
        my $text = $echo;
        $text =~ s/MARKER658/$marker/;
        open my $fh, '>', $file or die "write $file: $!";
        print {$fh} $text;
        close $fh or die "close $file: $!";
    }

    # Issue 657 supersedes the mode half of these cells (Ryan,
    # 20 Dec 2026): one shared strip list on every face, so mode
    # is GONE from QUERY_STRING, the params JSON and params(),
    # never the last-wins string 658 pinned. Ajax still refuses
    # nothing and executes; ordinary duplicate x beside every
    # mode case stands last-wins exact, so a fix emptying the
    # carriers or collapsing ordinary pairs reds. Internal mode
    # travel (bookmark forward, source/edit, links) is untouched
    # above and stands as 658 navigation. dd_ordering, the 627
    # ordering carrier, rides every mode cell beside it (Sana
    # re-attack, 20 Dec 2026): Ajax saves nothing, so the field
    # steers nothing here, and a shared list built without it
    # must red these carriers, not green leaving the ordering
    # carrier in handler code and environment.
    # One Ajax cell, five judgements: status, the handler's own
    # marker, and the carriers exact - never ARRAY(0x, never a
    # JSON array, never a reference where a string stood.
    my $ajax_cell = sub {
        my (%args) = @_;
        $args{request}{query} .= '&dd_ordering=o657'
          if ( $args{key} || 'mode' ) eq 'mode';
        my ( $r, $err ) = _request( $main, %{ $args{request} } );
        $r ||= [ 0, '', '', {} ];
        my $label = $args{label};
        my ( $key, $want ) = ( $args{key} || 'mode', $args{want} );
        is( $r->[0], 200, "$label: status 200, Ajax refuses nothing for a mode it never reads" )
          or diag $err;
        ok( index( $r->[2], $args{marker} ) >= 0,
            "$label: the handler really ran, its own marker in the stream" )
          or diag "body starts: " . substr( $r->[2], 0, 300 );
        my ($qs) = $r->[2] =~ /^QS=\[(.*)\]$/m;
        my ($pj) = $r->[2] =~ /PJ=\[(.*?)\n\]\nPM=/s;
        if ( $key eq 'mode' ) {
            ok( defined $qs && $qs !~ /(?:\A|&)(?:mode|dd_ordering)(?:=|&|\z)/
                  && $qs =~ /(?:\A|&)x=two(?:&|\z)/
                  && scalar( () = $qs =~ /(?:\A|&)x=/g ) == 1 && $qs !~ /ARRAY/,
                "$label: QUERY_STRING carries no mode or dd_ordering at all (657), ordinary duplicate x=two exactly once" )
              or diag "QUERY_STRING was: " . ( $qs // '(none)' );
            ok( defined $pj && $pj !~ /"(?:mode|dd_ordering)"\s*:/ && $pj =~ /"x"\s*:\s*"two"/,
                "$label: the params JSON carries no mode or dd_ordering (657), ordinary x as the string two" )
              or diag "params JSON was: " . ( $pj // '(none)' );
            ok( index( $r->[2], 'PM=[absent]' ) >= 0
                  && index( $r->[2], 'PO=[absent]' ) >= 0
                  && index( $r->[2], 'PX=[scalar:two]' ) >= 0 && $r->[2] !~ /ARRAY/,
                "$label: params() holds no mode or dd_ordering (657), ordinary x the last-wins string two" )
              or diag "body was: " . substr( $r->[2], 0, 300 );
        }
        else {
            ok( defined $qs && $qs =~ /(?:\A|&)\Q$key\E=\Q$want\E(?:&|\z)/
                  && scalar( () = $qs =~ /(?:\A|&)\Q$key\E=/g ) == 1 && $qs !~ /ARRAY/,
                "$label: QUERY_STRING carries $key=$want exactly once, the last value a string, never repeated pairs or ARRAY(0x" )
              or diag "QUERY_STRING was: " . ( $qs // '(none)' );
            ok( defined $pj && $pj =~ /"\Q$key\E"\s*:\s*"\Q$want\E"/ && $pj !~ /"\Q$key\E"\s*:\s*\[/,
                "$label: the params JSON carries $key as the string $want, never a JSON array" )
              or diag "params JSON was: " . ( $pj // '(none)' );
            ok( index( $r->[2], "PX=\[scalar:$want\]" ) >= 0,
                "$label: params() holds $key as the last-wins string $want, never a reference" )
              or diag "body was: " . substr( $r->[2], 0, 300 );
        }
    };
    my $saved = 'echo658-saved-ran';
    my $skill = 'echo658-skill-ran';

    $ajax_cell->( marker => $saved, want => 'one',
        label => '658 ajax control saved: a single mode=one',
        request => { path => '/ajax', method => 'GET', query => 'file=echo658.pl&mode=one&x=one&x=two' } );
    $ajax_cell->( marker => $saved, key => 'x', want => 'two',
        label => '658 ajax control saved: duplicate x, last wins as it always has',
        request => { path => '/ajax', method => 'GET', query => 'file=echo658.pl&x=one&x=two' } );
    $ajax_cell->( marker => $saved, want => 'two',
        label => '658 ajax control saved: query mode=one under body mode=two, the body wins whole',
        request => { path => '/ajax', method => 'POST', query => 'file=echo658.pl&mode=one&x=one&x=two', body => 'mode=two' } );

    $ajax_cell->( marker => $saved, want => 'two',
        label => '658 ajax saved: differing duplicates mode=one and mode=two in the query',
        request => { path => '/ajax', method => 'GET', query => 'file=echo658.pl&mode=one&mode=two&x=one&x=two' } );
    $ajax_cell->( marker => $saved, want => 'two',
        label => '658 ajax saved: identical duplicates mode=two and mode=two',
        request => { path => '/ajax', method => 'GET', query => 'file=echo658.pl&mode=two&mode=two&x=one&x=two' } );
    $ajax_cell->( marker => $saved, want => 'two',
        label => '658 ajax saved: a POST whose query carries differing duplicates',
        request => { path => '/ajax', method => 'POST', query => 'file=echo658.pl&mode=one&mode=two&x=one&x=two', body => 'probe658=1' } );
    $ajax_cell->( marker => $saved, want => 'two',
        label => '658 ajax saved: differing duplicates in the POST body itself',
        request => { path => '/ajax', method => 'POST', query => 'file=echo658.pl&x=one&x=two', body => 'mode=one&mode=two' } );
    $ajax_cell->( marker => $saved, want => 'two',
        label => '658 ajax saved: the /ajax/<file> route, differing duplicates',
        request => { path => '/ajax/echo658.pl', method => 'GET', query => 'mode=one&mode=two&x=one&x=two' } );
    $ajax_cell->( marker => $skill, want => 'two',
        label => '658 ajax skill: differing duplicates through the skill handler',
        request => { path => '/ajax/skill658/echo658.pl', method => 'GET', query => 'mode=one&mode=two&x=one&x=two' } );
    $ajax_cell->( marker => $skill, want => 'two',
        label => '658 ajax skill: identical duplicates through the skill handler',
        request => { path => '/ajax/skill658/echo658.pl', method => 'GET', query => 'mode=two&mode=two&x=one&x=two' } );

    # Lena pin-attack correction (19 Dec 2026): one and two
    # red a fix that judges unknown Ajax modes, but a fix
    # refusing only recognised contradictions, or mode=edit
    # alone, would green them. Ajax never reads the mode, so
    # recognised words stand as today too: it executes, and
    # the last value is the string handed over.
    $ajax_cell->( marker => $saved, want => 'render',
        label => '658 ajax saved: differing recognised duplicates mode=edit and mode=render',
        request => { path => '/ajax', method => 'GET', query => 'file=echo658.pl&mode=edit&mode=render&x=one&x=two' } );
    $ajax_cell->( marker => $saved, want => 'edit',
        label => '658 ajax saved: a single recognised mode=edit',
        request => { path => '/ajax', method => 'GET', query => 'file=echo658.pl&mode=edit&x=one&x=two' } );

    # Issue 546: caller-supplied Ajax code tokens are refused
    # before params are handed to a handler, even when transient
    # URLs are enabled. Saved and skill handlers above retain
    # the duplicate-parameter checks for configured Ajax routes.
    my $code = <<'PERL';
my $value = params()->{mode};
my $present = exists params()->{mode};
print "echo658-token-ran\n";
print 'PM=[' . ( $present ? ( ref($value) || 'scalar' ) . ':'
  . ( ref($value) eq 'ARRAY' ? join( ',', @{$value} ) : ( $value // '' ) ) : 'absent' ) . "]\n";
print 'PX=[scalar:' . ( params()->{x} // '' ) . "]\n";
print 'PO=[' . ( exists params()->{dd_ordering} ? params()->{dd_ordering} : 'absent' ) . "]\n";
PERL
    my $ajax_token = encode_payload($code);
    for my $case (
        [ 'differing duplicates mode=one and mode=two', 'mode=one&mode=two&x=one&x=two&dd_ordering=o657' ],
        [ 'identical duplicates mode=two and mode=two', 'mode=two&mode=two&x=one&x=two&dd_ordering=o657' ],
      )
    {
        my ( $name, $query ) = @{$case};
        my ( $r, $err ) = _request( $main, path => '/ajax', method => 'GET',
            query => "token=$ajax_token&$query" );
        $r ||= [ 0, '', '', {} ];
        is( $r->[0], 403, "546 ajax transient: $name, caller code token is refused" ) or diag $err;
        like( $r->[2], qr/caller-supplied token code never executes/,
            "546 ajax transient: $name, refusal names the caller-code policy" );
        unlike( $r->[2], qr/echo658-token-ran|PM=|PX=|PO=/,
            "546 ajax transient: $name, handler code and params output stay absent" );
    }
}

# Hostile Fault 2, the paper: three universal sentences in
# docs/wiki/HTTP-API.md are false as they stand - the action
# route prepares a page beside render, an accepted render
# under no-editor answers 200 and never 403, and the 400
# sentence stands without the qualifiers its own faces need.
# Negative pins only: the false words must not stand verbatim,
# whitespace judged whole so a rewrap cannot green them, and no
# replacement wording is pinned - the words are Stefan's and
# Tim's to choose, any honest truing passes. docs/ does not
# ship in the distribution, so a tarball run skips these four
# and nothing else in the file.
SKIP: {
    my $doc = File::Spec->catfile( $Bin, '..', 'docs', 'wiki', 'HTTP-API.md' );
    skip 'docs/wiki does not ship in the distribution', 4 if !-f $doc;
    my $text = _read_file($doc);
    $text =~ s/\s+/ /g;
    ok( length $text && index( $text, 'issue 658' ) >= 0,
        '658 paper premise: HTTP-API.md stands and carries the issue 658 account judged below' );
    ok( index( $text, 'only render, Play included, prepares a page' ) < 0,
        '658 paper: no sentence claims only render prepares a page, the action route prepares one too' );
    ok( index( $text, 'an accepted mode under no-editor is 403' ) < 0,
        '658 paper: no sentence claims an accepted mode under no-editor is 403, render there answers 200' );
    ok( index( $text,
            'an unknown mode, a query and body mode that disagree, or differing duplicate `mode` keys in one string is 400 `Invalid mode` before anything is saved or executed and before no-editor' ) < 0,
        '658 paper: the unqualified universal 400 sentence does not stand, its faces carry their qualifiers' );
}

# ----------------------------------------------------------------
# 672 composition seam (master 737fb356bffe, 20 Dec 2026).
# 672 merged the root no-BOOKMARK seat - the autosave 403 JSON,
# the form refused editor standing, the cannot-save guide -
# into the same root_response this branch taught to judge the
# mode first, and no suite staged the two together: t/1219's
# root bad-mode cells all carry a BOOKMARK, t/1223 and t/1222
# post mode=edit HTML with no CODE anywhere, and t/1191's
# unnamed cells carry no bad mode and no counter. A composition
# that moved the no-id refusal, or a prepare, before the mode
# judgement, or prepared the refused editor, passed all four.
# One counter fixture closes it here, CODE1, CODE2, the template
# PERL block and the eval helper, NO BOOKMARK, tokens disabled
# as the default install stands, each typed version one the disk
# never held. The premise is load-bearing and asserted first:
# the same text WITH a BOOKMARK renders, each surface exactly
# once, so no +0 below can green on a fixture that never ran,
# and the saved page it leaves is the disk every refusal is
# judged against, byte for byte, beside the dashboards listing.
# The ordering pinned is the merged contract whole: a bad mode
# is 400 Invalid mode plain and no-leak before the no-id seat
# and before no-editor, an accepted autosave meets the 672 JSON
# only with the editor on, a form Play or Save stands in the
# refused editor typed whole with nothing executed, and the
# tokens-allowed road beside them still answers its 409 and
# still renders, so a fix that refuses or inerts everything
# reds on the control.
# ----------------------------------------------------------------
{
    delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};

    # Seam shapes. The 672 ack exact by meaning, never spelling:
    # the JSON content type, a decoded body holding saved 0 and
    # the one error and no key beside them, and none of the page
    # in body or headers. The refused editor is the editor shape
    # whole - typed text, every section, no computed marker -
    # beside its alert words and the cannot-save guide, never the
    # machine JSON handed to a person. No-editor is its plain
    # line exact, so the 672 JSON answering there reds by shape
    # as well as by the words a client would key on.
    $shape{no_bookmark_json} = sub {
        my ($r) = @_;
        my $ack = eval { JSON::XS->new->decode( $r->[2] ) };
        return $r->[1] eq 'application/json; charset=utf-8'
          && ref($ack) eq 'HASH'
          && join( ',', sort keys %{$ack} ) eq 'error,saved'
          && $ack->{saved} == 0
          && $ack->{error} eq 'no BOOKMARK to save'
          && _no_leak($r);
    };
    $shape{refused_nobook_editor} = sub {
        my ($r) = @_;
        return $shape{editor}->(@_)
          && index( $r->[2], 'id="instruction-form"' ) >= 0
          && index( $r->[2], 'role="alert"' ) >= 0
          && index( $r->[2],
                'Transient token URLs are disabled: this page has no BOOKMARK, '
              . 'so nothing was saved or rendered. Your edit stands below - '
              . 'add a BOOKMARK and try again.' ) >= 0
          && index( $r->[2], '<h3>How saving works</h3>' ) >= 0
          && index( $r->[2],
                'This page cannot save yet. Add a BOOKMARK first - it names '
              . 'the page and where it is saved. After that, edits save '
              . 'automatically when you move out of the editor, and Save '
              . 'page saves straight away.' ) >= 0
          && index( $r->[2], '"no BOOKMARK to save"' ) < 0;
    };
    $shape{no_editor_plain} = sub {
        my ($r) = @_;
        return $r->[1] =~ m{text/plain}
          && $r->[2] eq "Dashboard serve is running in read-only no-editor mode.\n"
          && index( $r->[2], 'no BOOKMARK to save' ) < 0
          && _no_leak($r);
    };

    my $nobook = sub { _instruction( $main, tag => 'nobook', version => $_[0] ) };
    my $with   = _instruction( $main, tag => 'nobook', id => 'seam658', version => 'vseampremise' );
    ok( $nobook->('vseampremise') !~ /^BOOKMARK:/m,
        '658 672-seam premise: the fixture the cells post carries no BOOKMARK section at all' );
    ok( $with =~ /^BOOKMARK: seam658$/m,
        '658 672-seam premise: the same counter text with a BOOKMARK is the one rendered first' );
    $main->{store}->save_page(
        Developer::Dashboard::PageDocument->from_instruction($with) );
    _cell( $main, tag => 'nobook', want => 1, status => 200, shape => 'render',
        version => 'vseampremise',
        label => '658 672-seam premise: the same text with a BOOKMARK renders, tokens disabled',
        request => { path => '/app/seam658', method => 'GET' } );
    my $seam_disk = $main->{store}->read_saved_entry('seam658') // '';
    ok( index( $seam_disk, 'version658-vseampremise' ) >= 0,
        '658 672-seam premise: the saved page on disk is the premise version, the bytes every refusal is judged against' );
    my $dashboards = File::Spec->catdir( $main->{home}, '.developer-dashboard', 'dashboards' );
    my $listing = sub {
        opendir my $dh, $dashboards or return '(unreadable)';
        return join ',', sort grep { !/\A\./ } readdir $dh;
    };
    my $standing_listing = $listing->();

    # 1. An accepted autosave edit meets the 672 seat and nothing
    # else: 403, the JSON exact, the counter +0, the disk the
    # premise bytes still.
    _cell( $main, tag => 'nobook', want => 0, status => 403, shape => 'no_bookmark_json',
        label => '658 672-seam 1: autosave mode=edit, no BOOKMARK, is the 403 JSON exact',
        request => { path => '/', method => 'POST',
            body => _form( dd_autosave => 1, mode => 'edit', instruction => $nobook->('vseamauto') ) } );
    is( $main->{store}->read_saved_entry('seam658'), $seam_disk,
        '658 672-seam 1: the disk is byte for byte unchanged after the refused autosave' );

    # 2. The mode is judged before the no-id seat, autosave
    # included, in every bad spelling: 400 Invalid mode plain
    # and no-leak, never the 403 JSON a client would read as a
    # missing BOOKMARK, nothing executed.
    _cell( $main, tag => 'nobook', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 672-seam 2: autosave an unknown mode, no BOOKMARK, 400 first and never the 672 JSON',
        request => { path => '/', method => 'POST',
            body => _form( dd_autosave => 1, mode => 'bogus658', instruction => $nobook->('vseambogus') ) } );
    _cell( $main, tag => 'nobook', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 672-seam 2: autosave contradicted, query mode=edit over body mode=render, 400 first and never the 672 JSON',
        request => { path => '/', method => 'POST', query => 'mode=edit',
            body => _form( dd_autosave => 1, mode => 'render', instruction => $nobook->('vseamcontra') ) } );
    _cell( $main, tag => 'nobook', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 672-seam 2: autosave differing duplicates mode=edit and mode=render, 400 first, last-wins and the 672 JSON both red',
        request => { path => '/', method => 'POST',
            body => 'dd_autosave=1&mode=edit&mode=render&instruction=' . uri_escape( $nobook->('vseamdup') ) } );

    # 3. A form Play and a form Save stand in the refused editor
    # at the 403 they earned, typed whole with the cannot-save
    # guide, and the counter is the execution bar no HTML-only
    # suite could give: Play intent executes nothing here.
    _cell( $main, tag => 'nobook', want => 0, status => 403, shape => 'refused_nobook_editor',
        version => 'vseamplay',
        label => '658 672-seam 3: form Play mode=render, no BOOKMARK, is the refused editor standing typed whole',
        request => { path => '/', method => 'POST',
            body => _form( mode => 'render', instruction => $nobook->('vseamplay') ) } );
    _cell( $main, tag => 'nobook', want => 0, status => 403, shape => 'refused_nobook_editor',
        version => 'vseamsave',
        label => '658 672-seam 3: form Save mode=edit, no BOOKMARK, is the refused editor standing typed whole',
        request => { path => '/', method => 'POST',
            body => _form( mode => 'edit', instruction => $nobook->('vseamsave') ) } );
    is( $main->{store}->read_saved_entry('seam658'), $seam_disk,
        '658 672-seam 3: the disk is byte for byte unchanged after the refused Play and Save' );

    # 4. A bad mode on the form road never reaches the editor
    # standing: 400 plain and no-leak, no form, no typed text
    # handed back, nothing executed.
    _cell( $main, tag => 'nobook', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 672-seam 4: form an unknown mode, no BOOKMARK, 400 first and never the editor standing',
        request => { path => '/', method => 'POST',
            body => _form( mode => 'bogus658', instruction => $nobook->('vseamformbogus') ) } );

    # 5. No-editor stands between the mode judgement and the
    # no-id seat: an accepted autosave answers the no-editor 403
    # plain, never the 672 JSON, and a bad mode there is still
    # 400 first, so neither refusal can swallow the other.
    $main->{config}->save_global_web_settings( no_editor => 1 );
    _cell( $main, tag => 'nobook', want => 0, status => 403, shape => 'no_editor_plain',
        label => '658 672-seam 5: no-editor autosave mode=edit, no BOOKMARK, is the no-editor 403 and never the 672 JSON',
        request => { path => '/', method => 'POST',
            body => _form( dd_autosave => 1, mode => 'edit', instruction => $nobook->('vseamnoed') ) } );
    _cell( $main, tag => 'nobook', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 672-seam 5: no-editor autosave an unknown mode, no BOOKMARK, 400 before no-editor and before the no-id seat',
        request => { path => '/', method => 'POST',
            body => _form( dd_autosave => 1, mode => 'bogus658', instruction => $nobook->('vseamnoedbad') ) } );
    $main->{config}->save_global_web_settings( no_editor => 0 );

    # 6. The tokens-allowed control, the same fixture: the
    # autosave is its standing 409 JSON with the counter +0, and
    # Play really renders, each surface exactly once, so the seam
    # refusals above are the configuration talking and never a
    # page that had quietly stopped working.
    {
        local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
        _cell( $main, tag => 'nobook', want => 0, status => 409, shape => 'no_bookmark_json',
            label => '658 672-seam 6: tokens allowed, autosave mode=edit, no BOOKMARK, is the standing 409 JSON exact',
            request => { path => '/', method => 'POST',
                body => _form( dd_autosave => 1, mode => 'edit', instruction => $nobook->('vseamallow') ) } );
        _cell( $main, tag => 'nobook', want => 1, status => 200, shape => 'render',
            version => 'vseamallowplay',
            label => '658 672-seam 6: tokens allowed, Play mode=render, no BOOKMARK, renders the typed page once',
            request => { path => '/', method => 'POST',
                body => _form( mode => 'render', instruction => $nobook->('vseamallowplay') ) } );
    }

    is( $main->{store}->read_saved_entry('seam658'), $seam_disk,
        '658 672-seam final: the saved page is byte for byte the premise after every refusal and the control' );
    is( $listing->(), $standing_listing,
        '658 672-seam final: no page was created or dropped anywhere in the block, the dashboards listing whole' );
}

chdir $Bin or die "chdir back: $!";

__END__

=head1 NAME

t/1219-issue658-inert-edit-source.t - edit and source execute nothing, skill mode=source shows source, skill mode=edit on a render route refuses, render and Play execute once

=head1 PURPOSE

Pins issue 658. A counter file takes one letter from CODE1,
one from CODE2 and one from a template PERL block, and every
edit and source face of a saved page, a root instruction, a
transient token and a skill page must move it by nothing while
answering its own shape whole. An unknown mode refuses with a
4xx. Skill mode=source shows source inertly through the /app
fallback, the dd_render navigation, the /skill route, the
/skill bookmarks route and an internal bookmark forward, and
answers 403 under no-editor exactly as the source route does.
A hanging CODE editor, a hanging template editor and a
hanging skill source open inside a 30 second bounded child.
Render, Play and the render after a blur autosave execute each
surface exactly once, with the disk judged beside every POST.
A stray mode on a named edit or source route - render, unknown,
case or whitespace variant, empty, duplicated, or query and
body in disagreement - executes nothing and answers a refusal
leaking no source or the route's own inert shape; every refusal
in the file, the read-only 409s included, is held to that same
no-leak bar. The STRICT round (comment 7869220622) pins
skill mode=edit on the named render entry points above, GET
and POST,
instruction and autosave beside it included, refused before
prepare at the standing mode contract's exact 400 Invalid
mode, no editor and no Play path, 400 under no-editor too
because the mode judgement stands before the 403 there; and
a contradicted or unknown mode through the internal bookmark
forward to the skill page refused 400 before execution in
either order, agreement on source or render standing. The
Amara round adds the load-bearing hang premises, the saved
render route pinned as today in every mode spelling direct,
marked and forwarded, the whole no-editor ordering (accepted
403, invalid 400 first, read-only 409s editor-enabled
only and 403 under no-editor), the real
skill dd_play marked POST, and differing duplicate modes
refused 400 with identical duplicates accepted. The hostile
round pins Ajax as today outside the mode judgement: a real
saved handler, a real skill handler and the transient token
code block execute with duplicate mode keys, differing and
identical, and read the last value a string in QUERY_STRING,
the params JSON and params(), never an array; and three false
universal sentences in the HTTP API wiki paper must not stand
verbatim, no replacement wording pinned. The 672 seam round
crosses the mode judgement with the root no-BOOKMARK seat on
one counter fixture, tokens disabled: the autosave 403 JSON
exact, bad modes 400 plain before the no-id seat and before
no-editor, form Play and Save in the refused editor typed
whole at counter +0, and the tokens-allowed 409 and render
beside them. Custom skill
routes and a skill index are not staged and not claimed.

=head1 WHY IT EXISTS

Opening an editor or a source view ran the page CODE with the
request parameters and threw the output away, so edit was a
parameterised execution face render is not, hanging CODE made
the editor unopenable, and skill mode=source was ignored and
rendered. The templates are a second execution surface beside
CODE, which is why the counter carries a template letter and
the hanging cells include a template hang with no CODE
anywhere: a CODE-only skip must fail this file, and so must a
denylist that lets an unknown mode fall through to an editor.

=head1 WHEN TO USE

Run when changing page preparation, the editor, source, root,
token or skill dispatch faces, the no-editor refusals, or the
Play and autosave saves.

=head1 HOW TO USE

  prove -lv t/1219-issue658-inert-edit-source.t

Server only, no Node; the four paper cells alone skip where
docs/ does not ship in the distribution. Two fresh homes, the real app
handle() on loopback with a host header, and bounded children
for the hanging cells, so the file reds in words where a page
hangs and never hangs a suite. The three hang render premises
each spend their full 15 second bound by design, fixed or not,
because a render of a hanging page hangs; the inert children
answer inside 30 seconds once the fix stands.

=head1 WHAT USES IT

The issue 658 branch and its proof legs. AC5, the security
scan, is a later gate no cell here stands for. The header
names the unpinned faces and the rulings owed: an empty
duplicate beside a mode, a marked POST naming a forward id,
raw URL and provider pages, a skill index, custom skill
routes, action params (no runner reads them today, the audit
named in the header) and nav, the
command line faces, and the wire itself.

=head1 EXAMPLES

  prove -lv t/1219-issue658-inert-edit-source.t t/1191-issue612-play-after-typing.t

Residuals, not gate: the socket and browser wire, Windows and
Mac until their legs run the file, and a leg whose plain child
startup outlasts 30 seconds, which reds the healthy premise
by name. The test number 1219 is Ryan's, renumbered after a
collision with issue 656, as the header records.

=cut
