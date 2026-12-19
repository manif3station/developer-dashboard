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
# Named limits and unpinned faces, by the ACs-govern ruling,
# not widened silently. A ruling is owed if any of these is
# wanted in scope:
# - The saved render route carrying a mode, /app/<id> with
#   mode=source, mode=edit or an unknown mode. It renders
#   unconditionally today. AC3 names the ignored mode for
#   skill pages only, so whether a mode on the saved render
#   route is an edit/source face at all is ambiguous, and
#   demanding an editor there could pin a new feature as a
#   bug fix. The skill render route IS pinned, unknown mode
#   included, because AC3 makes that route read the mode.
#   The STRICT forward cells keep that boundary: skill
#   destination only, a mode forwarded to a saved render
#   route unpinned in either direction, and a saved target's
#   own query mode against an incoming one unpinned too,
#   incoming-over-saved being the forward's ordinary
#   precedence and no ruling naming mode an exception.
# - Skill and saved raw URL bookmarks (no CODE of their own to
#   execute), provider pages, and custom skill app routes
#   (they converge on the same dispatcher response the four
#   pinned skill entry points and the internal bookmark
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
# - The action route, ajax and nav fragments. The ticket's
#   possible solution keeps action and ajax executing as
#   designed, and the action route's prepared state is
#   load-bearing; this harness configures no action runner,
#   so an action guard cell could not be staged honestly
#   here and none is faked. Fixtures keep the counter out of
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
# An exact plan, never done_testing: a dropped loop or a
# shrunk matrix reds as a count, it does not shrink silently.
use Test::More tests => 499;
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
    for my $needle (
        'name="instruction"', 'Pin658',    'version658-', 'BOOKMARK:',
        'HTML:',              'CODE1:',    'CODE2:',      'body658-',
        'counter658-',        '[% PERL',   'ran658-',     'tt658-',     'ev658-',
      )
    {
        return 0 if index( $r->[2], $needle ) >= 0;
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
    return 1 if $tag !~ /\A(?:saved|root|token|skill)\z/;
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
    ok( $r->[0] == 200 || ( $r->[0] >= 400 && $r->[0] < 500 ),
        "$label: the route's inert 200 or a 4xx refusal, never a 5xx (got $r->[0])" )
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

sub _disk_like {
    my ( $ctx, $id, $needle, $label ) = @_;
    my $disk = eval { $ctx->{store}->read_saved_entry($id) } // '';
    ok( index( $disk, $needle ) >= 0, $label )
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
        label => '658 AC1 saved: source POST, any method',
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

    _cell( $main, tag => 'root', want => 1, status => 200, shape => 'render',
        label => '658 premise root: instruction POST mode=render',
        request => { path => '/', method => 'POST',
            body => _form( mode => 'render', instruction => $root->('base') ) } );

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
        _instruction( $main, tag => 'token' ) );
    ($token) = $main->{store}->editable_url($page) =~ /token=(.+)\z/;
    ok( defined $token && length $token,
        '658 premise token: the store mints a transient token for the fixture' );

    _cell( $main, tag => 'token', want => 1, status => 200, shape => 'render',
        label => '658 premise token: mode=render',
        request => { path => '/', method => 'GET', query => "mode=render&token=$token" } );
    _cell( $main, tag => 'token', want => 0, status => 200, shape => 'editor',
        label => '658 AC1 token: mode=edit with an ordinary parameter',
        request => { path => '/', method => 'GET', query => "mode=edit&probe658=1&token=$token" } );
    _cell( $main, tag => 'token', want => 0, status => 200, shape => 'source',
        label => '658 AC1 token: mode=source',
        request => { path => '/', method => 'GET', query => "mode=source&probe658=1&token=$token" } );
    _cell( $main, tag => 'token', want => 0, status => 200, shape => 'editor',
        label => '658 AC1 token: no mode at all, the editor default',
        request => { path => '/', method => 'GET', query => "token=$token" } );
    _cell( $main, tag => 'token', want => 0, status => '4xx', shape => 'refusal',
        label => '658 AC1 token: an unknown mode',
        request => { path => '/', method => 'GET', query => "mode=bogus658&token=$token" } );
}

# ----------------------------------------------------------------
# Skill page, staged as an installed skill shipping its own
# dashboards folder, the t/1191 shape. AC1 for its editor and
# source routes, AC3 for every render entry point that today
# ignores mode=source and renders: the /app fallback, the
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
    _cell( $main, tag => 'skill', want => 0, status => 409, shape => 'readonly',
        label => '658 control skill: editor POST mode=edit is the read-only 409',
        request => { path => '/app/skill658/page658/edit', method => 'POST',
            body => _form( mode => 'edit', instruction => $skill_text ) } );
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
    _stray_cell( $main, tag => 'token', shapes => ['source'],
        label => '658 stray token: POST query source over body render',
        request => { path => '/', method => 'POST', query => "mode=source&token=$token", body => 'mode=render' } );
    _stray_cell( $main, tag => 'token', shapes => [ 'editor', 'source' ],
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
# shows source on every entry point; an unknown mode refuses
# on every entry point, not the /app fallback alone; every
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
# carrying a mode, direct or forwarded, stays unpinned exactly
# as the header names it - no cell here changes it silently in
# either direction, and a ruling is still owed if it is wanted.
# The saved target's own query mode against an incoming one is
# likewise unpinned: incoming-over-saved is the forward's
# ordinary precedence for every parameter, and no ruling names
# mode an exception.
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
        my ( $name, $path, $query ) = @_;
        my $out = File::Spec->catfile( $ctx->{home}, "out658-$name.txt" );
        my $log = File::Spec->catfile( $ctx->{home}, "log658-$name.txt" );
        local $ENV{PERL5LIB} = $perl5lib;
        my $result = run_bounded(
            command => [ $^X, $child, $ctx->{home}, $path, $query // '', $out, $log ],
            seconds => 30,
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
        [ 'hangcode', 'a hanging CODE page editor', '/app/hangcode658/edit', '', 'editor', 'body658-hangcode' ],
        [ 'hangtt', 'a hanging template page editor, no CODE anywhere', '/app/hangtt658/edit', '', 'editor', 'body658-hangtt' ],
        [ 'hangskill', 'a hanging skill page mode=source', '/app/hang658/page658', 'mode=source', 'source', 'body658-hangskill' ],
      )
    {
        my ( $tag, $name, $path, $query, $shape, $marker ) = @{$case};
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
# source route does, on every entry point, so AC3 opens no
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
        [ 'the /app fallback', '/app/skill658/page658' ],
        [ 'the /skill route', '/skill/skill658/page658' ],
        [ 'an internal bookmark forward', '/app/fwd658' ],
      )
    {
        my ( $name, $path ) = @{$case};
        _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
            label => "658 strict no-editor skill: mode=edit through $name is 400 Invalid mode, the mode judged before no-editor",
            request => { path => $path, method => 'GET', query => 'mode=edit' } );
    }
    _cell( $main, tag => 'skill', want => 0, status => 400, shape => 'invalid_mode',
        label => '658 strict no-editor forward: query mode=edit over body mode=render refused before execution',
        request => { path => '/app/fwd658', method => 'POST',
            query => 'mode=edit', body => 'mode=render' } );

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
skill mode=edit on every render entry point, GET and POST,
instruction and autosave beside it included, refused before
prepare at the standing mode contract's exact 400 Invalid
mode, no editor and no Play path, 400 under no-editor too
because the mode judgement stands before the 403 there; and
a contradicted or unknown mode through the internal bookmark
forward to the skill page refused 400 before execution in
either order, agreement on source or render standing.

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

Server only, no Node, no skips. Two fresh homes, the real app
handle() on loopback with a host header, and bounded children
for the hanging cells, so the file reds in words where a page
hangs and never hangs a suite. Before the fix the three
hanging children each spend their full 30 second bound; after
it the file is quick.

=head1 WHAT USES IT

The issue 658 branch and its proof legs. AC5, the security
scan, is a later gate no cell here stands for. The header
names the unpinned faces and the rulings owed: a mode on the
saved render route direct or forwarded, a saved target's own
query mode, raw
URL and provider pages, custom skill routes, action,
ajax and nav, the
command line faces, and the wire itself.

=head1 EXAMPLES

  prove -lv t/1219-issue658-inert-edit-source.t t/1191-issue612-play-after-typing.t

Residuals, not gate: the socket and browser wire, Windows and
Mac until their legs run the file, and a leg whose plain child
startup outlasts 30 seconds, which reds the healthy premise
by name. The test number 1219 is Ryan's, renumbered after a
collision with issue 656, as the header records.

=cut
