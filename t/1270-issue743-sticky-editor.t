# Issue 743 pins: sticky editor top bar, desktop rail scrolling
# its own column (Ada pass 41, picture on the issue, Michael IN
# 6.59 P2). The unproven half is the rail, so geometry is judged
# in a real Chromium render of the served editor, never CSS text
# alone: the served page is written whole, a test-only measuring
# script is appended (it changes no product road; it scrolls,
# focuses and reports rectangles), and every cell judges the
# outcome - bar at the viewport top at the bottom of a long page,
# Play hit-testable, rail under the bar with its own scroll,
# first and last entries reachable, caret block not under the
# bar. Mechanism is undictated except where the ticket dictates:
# CSS only, phone position only, desktop rail above the standing
# 900px breakpoint, print never repeats the bar.
#
# Stated honestly, judged on master 8f50df56b74e:
# - Rail entries are mostly <a> without href on master, so they
#   are not keyboard-focusable; focus order unchanged binds, and
#   the keyboard cell judges the focusable add entry (ICON)
#   scrolled into view inside the rail. Making every entry
#   focusable would be a focus-order change this ticket forbids.
# - The editor carries no modal or dialog element (native alert
#   only, above everything by the browser). Layering is proven
#   by hit-testing the bar over editor blocks; no modal cell is
#   faked. A dialog appearing on this surface reds the premise.
# - Headless Chromium will not open narrower than 500px here, so
#   the phone render is 500px (below the 900px breakpoint); the
#   390px eyeball at 99 percent is Ada's gate, not claimed here.
# - Short-page pixel identity is likewise the eyeball gate; here
#   the short page judges in-flow geometry: sticky chrome takes
#   exactly its standing place and the rail does not scroll.
# - Print is judged on the stylesheet roads (a print reset, or
#   sticky confined to screen), because a headless PDF's subset
#   glyphs cannot honestly count a repeated bar.
# - No Chromium: the render cells skip named, never passes. The
#   gate leg must carry Chromium for this file to decide.
# - Browser automation never ships in the CPAN release: this
#   file must stand excluded in MANIFEST.SKIP and dist.ini.
use strict;
use warnings;
use Config ();
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::PP ();
use Test::More;
use lib "$Bin/../blib/arch";
use lib "$Bin/../blib/lib";
use lib "$Bin/../lib";
use lib "$Bin/lib";
use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
use Local::BoundedCommand qw(run_bounded);
use Capture::Tiny qw(capture);

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
local $ENV{USER} = 'r743';
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
chdir $home or die "chdir $home: $!";

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
my $config   = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $auth     = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $app      = Developer::Dashboard::Web::App->new(
    auth => $auth, config => $config, pages => $store, sessions => $sessions );

my $sep = ':' . ( '-' x 80 ) . ':';
sub stage {
    my ( $id, $src ) = @_;
    my $f = $store->page_file($id);
    make_path( dirname($f) );
    open my $h, '>:raw', $f or die "$f: $!";
    print $h $src;
    close $h or die "$f: $!";
}
# Long page: TITLE through CODE12, HEAD and ICON missing (their
# rail entries are the focusable add links), CODE6 one line so a
# focused caret block is shorter than the viewport.
my $long = "TITLE: Long page\n$sep\nBOOKMARK: long743\n$sep\nHTML: <p>hi</p>\n";
for my $n ( 1 .. 12 ) {
    my $body = $n == 6 ? 'my $small = 6;'
      : join( "\n", map { "my \$x${n}_$_ = $_;" } 1 .. 14 );
    $long .= "$sep\nCODE$n: $body\n";
}
stage( 'long743',  $long );
( my $lt = $long ) =~ s/TITLE: Long page/TITLE: A very long dashboard page title that a real user could easily write for a deployment and release checklist page/;
$lt =~ s/BOOKMARK: long743/BOOKMARK: longtitle743/;
stage( 'longtitle743', $lt );
stage( 'short743', "TITLE: Short\n$sep\nBOOKMARK: short743\n$sep\nHTML: <p>hi</p>\n" );

sub get {
    my ($path) = @_;
    my $r = $app->handle(
        path => $path, query => '', remote_addr => '127.0.0.1',
        headers => { host => '127.0.0.1' } );
    return ( $r->[0], ref $r->[2] ? '' : ( $r->[2] // '' ) );
}
my ( $lc, $long_html )  = get('/app/long743/edit');
my ( $sc, $short_html ) = get('/app/short743/edit');
is( $lc, 200, 'premise: long editor serves 200' );
is( $sc, 200, 'premise: short editor serves 200' );
ok( $long_html =~ /class="editor-topbar"/ && $long_html =~ /class="editor-rail"/
      && $long_html =~ /id="play-button"/ && $long_html =~ /id="editor-save-button"/
      && $long_html =~ /CODE12/,
    'premise: top bar, rail, Play, Save and CODE12 all stand' );
ok( $long_html !~ /<dialog[\s>]/ && $long_html !~ /showModal/,
    'premise: no modal or dialog on the editor surface (native alert only)' );

# Untouched surfaces: rendered page carries no editor chrome.
{
    my ( $c, $b ) = get('/app/long743');
    ok( $c == 200 && $b !~ /editor-topbar|editor-rail/,
        'rendered page: no editor chrome, sticky or otherwise' );
    # A missing page IS the editor on this product, so no
    # vacuous missing cell stands here; login and error are
    # the untouched surfaces.
    my $login = $auth->login_page( redirect_to => '/app/long743/edit' );
    ok( $login =~ /<form/ && $login =~ /password/i
          && $login !~ /editor-topbar|editor-rail|position:\s*sticky/,
        'login page: real login form, no editor chrome, nothing sticky' );
    my ( $c3, $b3 ) = get('/no-such-route-743');
    ok( $c3 == 404 && $b3 =~ /Not found/ && $b3 !~ /editor-topbar|editor-rail|sticky/,
        'error page: real 404, no editor chrome' );
}

# Print roads, on the served stylesheet: either a print reset
# puts bar and rail back in flow, or every sticky declaration
# stands inside a screen media block. Anything else can repeat
# the bar on printed pages.
sub _media_blocks {
    my ($css) = @_;
    my @blocks;
    while ( $css =~ /\@media\s*([^{]+)\{/g ) {
        my ( $cond, $start, $depth ) = ( $1, pos($css), 1 );
        my $i = $start;
        while ( $i < length $css && $depth ) {
            my $ch = substr $css, $i, 1;
            $depth++ if $ch eq '{';
            $depth-- if $ch eq '}';
            $i++;
        }
        push @blocks, [ $cond, substr( $css, $start, $i - $start - 1 ), $start, $i, $-[0] ];
        pos($css) = $i;
    }
    return @blocks;
}
{
    my ($css) = $long_html =~ m{<style>(.*?)</style>}s;
    $css //= '';
    # Cascade, not text presence (visitor mutants, 20 Dec): a
    # reset inside a comment, before the rules it resets, beaten
    # by !important, or beaten by a more specific sticky selector
    # resets nothing on paper. Comments go first, both roads.
    $css =~ s{/\*.*?\*/}{}gs;
    $css =~ s{/\*.*\z}{}s;
    my @blocks = _media_blocks($css);
    # Rules with their media context and stylesheet offset. Exact
    # selectors only on the print road: a reset on a descendant
    # resets nothing that sticks, and the sticky side is exact
    # too (the product rules are exact today), so specificity
    # can never silently beat the reset.
    my @rules;
    my $parse = sub {
        my ( $text, $base, $ctx ) = @_;
        while ( $text =~ /([^{}]+)\{([^{}]*)\}/g ) {
            my ( $sels, $d ) = ( $1, $2 );
            # Offset of the selector proper, never the match:
            # media blocks stand blanked to spaces in the base
            # text, and a rule immediately after one must not
            # inherit the blanked block's start and read as
            # standing before the reset it follows.
            my $sel_at = $-[1];
            my ($lead) = $sels =~ /\A(\s*)/;
            my $off = $base + $sel_at + length $lead;
            my @decls;
            for my $one ( split /;/, $d ) {
                next unless $one =~ /\A\s*([a-zA-Z-]+)\s*:\s*(.+?)\s*\z/s;
                my ( $prop, $val ) = ( lc $1, lc $2 );
                # Spaced "! important" is valid CSS and wins.
                my $imp = $val =~ s/\s*!\s*important\s*\z//i ? 1 : 0;
                push @decls, { prop => $prop, val => $val, imp => $imp, off => $off };
            }
            for my $sel ( split /,/, $sels ) {
                $sel =~ s/\A\s+|\s+\z//g;
                $sel =~ s/\s+/ /g;
                push @rules, { sel => $sel, ctx => $ctx, decls => \@decls } if length $sel;
            }
        }
    };
    my $base_css = $css;
    for my $b (@blocks) {
        substr( $base_css, $b->[4], $b->[3] - $b->[4] ) = ' ' x ( $b->[3] - $b->[4] );
    }
    $parse->( $base_css, 0, 'base' );
    $parse->( $blocks[$_][1], $blocks[$_][2], $_ ) for 0 .. $#blocks;
    # Media conditions judged, never substring-matched:
    # "screen and print" never matches, "not print" is not a
    # print block, and "print and (min-width:9999px)" resets
    # nothing on an ordinary page. A reset block must match
    # print unconditionally - a plain print arm (only allowed)
    # in the comma list. A screen-confined block is one whose
    # every arm names screen as its media type (features fine:
    # the desktop rail may stand in screen and min-width), so
    # no arm can reach paper. A block carrying a nested at-rule
    # is neither: its inner condition is not this block's.
    # Named bounds, ruled out of the pins: a string holding a
    # comment opener, and an attribute selector for the chrome
    # class - the hostile diff read owns those shapes.
    my $arms = sub { split /,/, $blocks[ $_[0] ][0] };
    my $plain = sub { $_[0] ne 'base' && $blocks[ $_[0] ][1] !~ /@/ };
    my $is_print = sub {
        $plain->( $_[0] )
          && grep { /\A\s*(?:only\s+)?print\s*\z/i } $arms->( $_[0] );
    };
    my $is_screen = sub {
        return 0 unless $plain->( $_[0] );
        my @a = $arms->( $_[0] );
        return @a && !grep { !/\A\s*(?:only\s+)?screen(?:\s+and\s+\S.*)?\s*\z/is } @a;
    };
    # The declarations print must undo, by element and property
    # group (overflow and overflow-y are one cascade fight).
    # A selector targets the element when its last compound
    # names it; descendants and -entry/-actions never count.
    my @relevant;
    for my $r (@rules) {
        my ($last) = $r->{sel} =~ /([^\s>+~]+)\z/;
        my $el = $last =~ /\.editor-topbar(?![\w-])/ ? '.editor-topbar'
          : $last =~ /\.editor-rail(?![\w-])/ ? '.editor-rail' : next;
        for my $d ( @{ $r->{decls} } ) {
            my $g = $d->{prop} =~ /\Aoverflow(?:-y)?\z/ ? 'overflow' : $d->{prop};
            next unless $g eq 'position'
              || ( $el eq '.editor-rail' && $g =~ /\A(?:max-height|height|overflow)\z/ );
            push @relevant, { %$d, el => $el, group => $g,
                sel => $r->{sel}, ctx => $r->{ctx} };
        }
    }
    my $reset_val = sub {
        my ( $g, $v ) = @_;
        return $v =~ /\Astatic\z/                if $g eq 'position';
        return $v =~ /\A(?:none|unset)\z/        if $g eq 'max-height';
        return $v =~ /\A(?:auto|unset)\z/        if $g eq 'height';
        return $v =~ /\Avisible(?:\s+visible)?\z/;
    };
    my $harmless = sub {
        my ($d) = @_;
        return $d->{val} =~ /\A(?:static|relative)\z/ if $d->{group} eq 'position';
        return $reset_val->( $d->{group}, $d->{val} );
    };
    my $print_reset = 0;
    for my $i ( 0 .. $#blocks ) {
        next unless $is_print->($i);
        # Static alone clips the rail on paper: its viewport
        # height and own scroll must go too. The LAST print
        # declaration per group is the one paper sees.
        my %last;
        for my $d ( grep { $_->{ctx} eq $i && $_->{sel} eq $_->{el} } @relevant ) {
            $last{ $d->{el} }{ $d->{group} } = $d;
        }
        my @want = ( [ '.editor-topbar', 'position' ],
            map { [ '.editor-rail', $_ ] } qw(position max-height height overflow) );
        my $ok = 1;
        for my $w (@want) {
            my $d = $last{ $w->[0] }{ $w->[1] };
            $ok = 0, last unless $d && $reset_val->( $w->[1], $d->{val} );
            # Every other declaration paper can see in this
            # group, this block's own included (a more specific
            # sticky beside the reset beats it just the same):
            # exact selector, standing before the reset (equal
            # specificity, later wins), and !important only when
            # the reset matches it. Screen-confined declarations
            # never reach paper, and a harmless in-flow value hurts
            # on no side of the reset.
            for my $o ( grep { $_ != $d && !$is_screen->( $_->{ctx} ) && !$harmless->($_)
                    && $_->{el} eq $w->[0] && $_->{group} eq $w->[1] } @relevant ) {
                $ok = 0 if $o->{sel} ne $o->{el}
                  || $o->{off} > $d->{off}
                  || ( $o->{imp} && !$d->{imp} );
            }
        }
        $print_reset = 1 if $ok;
    }
    # Screen road: sticky really confined to screen, and nothing
    # print can see sticks, clips or scrolls the chrome - print
    # blocks included, a sticky written in print is the fault
    # itself (a harmless in-flow value anywhere is fine).
    my $screen_only =
      ( grep { $is_screen->( $_->{ctx} ) && $_->{group} eq 'position'
            && $_->{val} =~ /\Asticky\z/ } @relevant )
      && !( grep { !$is_screen->( $_->{ctx} ) && !$harmless->($_) } @relevant );
    ok( $print_reset || $screen_only,
        'print: exact bar and rail reset wins the cascade in print (after what it resets, importance matched, no comment), or all of it confined to screen' );
    ok( $css !~ /https?:\/\//, 'no external asset in the editor stylesheet' );
}

# Packaging: browser automation never ships in CPAN.
{
    for my $f ( 'MANIFEST.SKIP', 'dist.ini' ) {
        my $p = File::Spec->catfile( $Bin, '..', $f );
        my $t = '';
        if ( open my $h, '<', $p ) { local $/; $t = <$h> // ''; close $h }
        ok( $t =~ /1270-issue743-sticky-editor/,
            "packaging: t/1270 excluded in $f" );
    }
}

# --- Real render -------------------------------------------------
my $browser = $ENV{DD_743_BROWSER};
if ( !$browser || !-x $browser ) {
    $browser = undef;
    CANDIDATE:
    for my $name (qw(google-chrome-stable google-chrome chromium-browser chromium chrome)) {
        for my $dir ( File::Spec->path() ) {
            my $p = File::Spec->catfile( $dir, $name );
            if ( -x $p ) { $browser = $p; last CANDIDATE }
        }
    }
}

my $measure = <<'JS';
<script>
window.addEventListener('load', function(){
 var R={}, q=function(s){return document.querySelector(s)},
     qa=function(s){return [].slice.call(document.querySelectorAll(s))};
 var rect=function(e){if(!e)return null;var r=e.getBoundingClientRect();
   return {t:r.top,b:r.bottom,l:r.left,r:r.right,h:r.height,w:r.width}};
 var bar=q('.editor-topbar'), rail=q('.editor-rail'), form=q('#instruction-form');
 R.vw=innerWidth; R.vh=innerHeight; R.docH=document.documentElement.scrollHeight;
 R.bar0=rect(bar); R.rail0=rect(rail); R.form0=rect(form);
 R.entries=qa('.editor-rail-entry').length;
 R.names=qa('.editor-rail-name').map(function(e){return e.textContent});
 R.railSH=rail.scrollHeight; R.railCH=rail.clientHeight;
 R.barP=getComputedStyle(bar).position; R.railP=getComputedStyle(rail).position;
 R.railOv=getComputedStyle(rail).overflowY;
 R.railOver=getComputedStyle(rail).overscrollBehaviorY;
 R.buttons=qa('.editor-topbar button,.editor-topbar a').map(function(e){
   return (e.id||e.className)+':'+e.textContent.trim()});
 R.barKids=bar.children.length;
 R.play0=rect(q('#play-button')); R.save0=rect(q('#editor-save-button'));
 R.focusable=qa('.editor-rail-entry').filter(function(e){return e.hasAttribute('href')})
   .map(function(e){return e.querySelector('.editor-rail-name').textContent});
 R.tabindex=qa('.editor-topbar[tabindex],.editor-topbar [tabindex],.editor-rail[tabindex],.editor-rail [tabindex]').length;
 R.user=!!q('.editor-topbar .user-name-and-icon');
 window.scrollTo(0, document.documentElement.scrollHeight);
 R.scrollY=window.scrollY; R.barB=rect(bar); R.railB=rect(rail);
 R.play=rect(q('#play-button')); R.save=rect(q('#editor-save-button'));
 var p=q('#play-button').getBoundingClientRect();
 var el=document.elementFromPoint(p.left+p.width/2, Math.max(1,p.top+p.height/2));
 R.playHit=el?(el.id||el.className||el.tagName):null;
 var bb=bar.getBoundingClientRect();
 var under=document.elementFromPoint(Math.min(innerWidth-5,400), Math.max(1,bb.top+bb.height/2));
 R.barHit=under?((under.closest&&under.closest('.editor-topbar'))?'topbar':(under.className||under.tagName)):null;
 rail.scrollTop=rail.scrollHeight; R.railST=rail.scrollTop;
 var ents=qa('.editor-rail-entry');
 R.last=rect(ents[ents.length-1]); R.railAtEnd=rect(rail);
 rail.scrollTop=0; R.first=rect(ents[0]); R.railAtStart=rect(rail);
 rail.scrollTop=rail.scrollHeight;
 var f=qa('.editor-rail-entry').filter(function(e){return e.hasAttribute('href')})[0];
 if(f){ f.focus(); R.focused={name:f.querySelector('.editor-rail-name').textContent,
   rect:rect(f), rail:rect(rail), active:document.activeElement===f}; }
 // Caret block: from the bottom, focus the one-line CODE6 editor;
 // the browser scrolls it into view and the bar must not cover it.
 window.scrollTo(0, document.documentElement.scrollHeight);
 var blk=qa('.editor-block').filter(function(b){
   var n=b.querySelector('.editor-block-name'); return n&&n.textContent.trim()==='CODE6'})[0];
 if(blk){ var ta=blk.querySelector('.instruction-block-editor');
   ta.focus(); ta.setSelectionRange(0,0);
   R.caret={ta:rect(ta), blk:rect(blk), bar:rect(bar), active:document.activeElement===ta};
   window.scrollTo(0, document.documentElement.scrollHeight);
   blk.scrollIntoView();
   R.siv={blk:rect(blk), bar:rect(bar)}; }
 var d=document.createElement('pre'); d.id='dd743';
 d.textContent='DD743'+JSON.stringify(R)+'END743'; document.body.appendChild(d);
});
</script>
JS

sub render {
    my ( $html, $size, $label ) = @_;
    my $dir = tempdir( CLEANUP => 1 );
    my $f = File::Spec->catfile( $dir, 'page.html' );
    open my $h, '>:raw', $f or die "$f: $!";
    print $h $html, $measure;
    close $h or die "$f: $!";
    my $url = 'file://' . $f;
    $url =~ s{\\}{/}g;
    my ( $out, $err, $res ) = capture {
        run_bounded(
            command => [ $browser, '--headless=new', '--no-sandbox',
                '--disable-gpu', '--hide-scrollbars',
                "--window-size=$size", '--virtual-time-budget=8000',
                '--dump-dom', $url ],
            seconds => 90, label => "743 render $label" );
    };
    return undef if $res->{timed_out};
    return undef unless $out =~ m{<pre id="dd743">DD743(.*?)END743}s;
    my $json = $1;
    $json =~ s/&quot;/"/g; $json =~ s/&amp;/&/g;
    return eval { JSON::PP->new->decode($json) };
}
sub near { abs( $_[0] - $_[1] ) <= 2 }

SKIP: {
    # 40 render cells stand below (21 desktop, 901, 900, 2 long-title,
    # 10 phone, root, 3 short, short phone). A skip names
    # every one: a leg without Chromium never greens by
    # losing cells from the count.
    skip 'no Chromium on this host: 743 render cells unrun, never passes (gate leg must carry Chromium)', 40
      if !$browser;

    my $d = render( $long_html, '1280,600', 'desktop' );
    ok( $d, 'desktop: real render measured' ) or skip 'desktop render failed', 39;
    ok( $d->{entries} == 19 && $d->{names}[-1] eq 'CODE12' && $d->{docH} > $d->{vh} * 4,
        'desktop premise: 19 rail entries to CODE12, page many viewports tall' );
    ok( $d->{railSH} > $d->{vh},
        'desktop premise: rail content taller than the viewport' );
    ok( $d->{scrollY} > $d->{vh} * 3, 'desktop premise: scrolled to the bottom' );
    ok( near( $d->{barB}{t}, 0 ) && $d->{barB}{h} == $d->{bar0}{h},
        'desktop: top bar stands at the viewport top at the bottom, same height' );
    ok( $d->{play}{t} >= 0 && $d->{play}{b} <= $d->{vh}
          && $d->{save}{t} >= 0 && $d->{save}{b} <= $d->{vh} && $d->{user},
        'desktop: Play, Save and user visible at the bottom' );
    is( $d->{playHit}, 'play-button',
        'desktop: Play is the hit target, no block or overlay painted over it' );
    is( $d->{barHit}, 'topbar',
        'desktop: the bar itself wins hit-testing over the blocks beneath' );
    ok( near( $d->{barB}{t}, 0 ) && near( $d->{railB}{t}, $d->{barB}{b} ),
        'desktop: rail sticky exactly under the real bar, no gap, no overlap' );
    ok( $d->{railB}{b} <= $d->{vh} + 2 && $d->{railCH} < $d->{railSH} && $d->{railST} > 0,
        'desktop: rail fits the remaining viewport and scrolls its own column' );
    ok( $d->{railAtEnd}{t} >= 0 && $d->{railAtEnd}{b} <= $d->{vh} + 2 && $d->{last}{t} >= $d->{railAtEnd}{t} - 2 && $d->{last}{b} <= $d->{railAtEnd}{b} + 2,
        'desktop: last rail entry CODE12 reachable inside the rail scroll' );
    ok( $d->{railAtStart}{t} >= 0 && $d->{first}{t} >= $d->{railAtStart}{t} - 2 && $d->{first}{b} <= $d->{railAtStart}{b} + 2,
        'desktop: first rail entry reachable again at rail top' );
    ok( $d->{focused} && $d->{focused}{active} && $d->{focused}{rail}{t} >= 0
          && $d->{focused}{rect}{t} >= $d->{focused}{rail}{t} - 2
          && $d->{focused}{rect}{b} <= $d->{focused}{rail}{b} + 2,
        'desktop: focused rail add entry scrolled into view inside the rail' );
    ok( ( $d->{railOver} // 'auto' ) !~ /contain|none/,
        'desktop: no scroll trap - the rail never contains overscroll' );
    ok( $d->{caret} && $d->{caret}{active} && near( $d->{caret}{bar}{t}, 0 ) && $d->{caret}{ta}{t} >= $d->{caret}{bar}{b} - 2,
        'desktop: focused caret block never hidden under the bar' );
    ok( $d->{siv} && near( $d->{siv}{bar}{t}, 0 ) && $d->{siv}{blk}{t} >= $d->{siv}{bar}{b} - 2,
        'desktop: a block scrolled into view lands below the bar, not under it' );
    ok( $d->{barP} eq 'sticky' && $d->{railP} eq 'sticky',
        'desktop: sticky, not fixed - chrome stays in flow (ticket-dictated)' );
    is_deeply( $d->{buttons}, [ 'play-button:Play', 'editor-save-button:Save page' ],
        'desktop: same buttons, same order, same words' );
    # Programmatic scrollTop works under overflow:hidden, so
    # the computed value is the user-scroll pin (mouse, touch
    # and keyboard all die under hidden).
    ok( ( $d->{railOv} // '' ) =~ /\A(?:auto|scroll)\z/,
        'desktop: rail overflow-y auto or scroll - a person can scroll it, not only a script' );
    is_deeply( $d->{focusable}, [ 'ICON', 'HEAD' ],
        'desktop: focusable rail entries exact, focus order unchanged' );
    is( $d->{tabindex}, 0,
        'desktop: no tabindex anywhere in the editor chrome (no behaviour change)' );

    my $d901 = render( $long_html, '901,600', '901' );
    ok( $d901 && $d901->{vw} == 901 && ( $d901->{railOv} // '' ) =~ /\A(?:auto|scroll)\z/ && near( $d901->{barB}{t}, 0 ) && near( $d901->{railB}{t}, $d901->{barB}{b} )
          && $d901->{railST} > 0,
        '901px: desktop side of the breakpoint, rail sticky and scrolling' );

    my $d900 = render( $long_html, '900,600', '900' );
    ok( $d900 && $d900->{vw} == 900 && near( $d900->{barB}{t}, 0 ) && $d900->{railP} ne 'sticky'
          && $d900->{railP} ne 'fixed',
        '900px: phone side, bar sticky, rail keeps its standing layout' );

    my $p = render( $long_html, '500,700', 'phone' );
    ok( $p, 'phone: real render measured' ) or skip 'phone render failed', 14;
    ok( $p->{vw} == 500 && near( $p->{barB}{t}, 0 ) && $p->{play}{t} >= 0 && $p->{save}{b} <= $p->{vh},
        'phone: Play and Save in reach at the bottom' );
    is( $p->{playHit}, 'play-button', 'phone: Play hit-testable at the bottom' );
    ok( $p->{railP} ne 'sticky' && $p->{railP} ne 'fixed'
          && $p->{rail0}{t} > $p->{form0}{t},
        'phone: rail not sticky, standing order after the form' );
    is_deeply( $p->{buttons}, [ 'play-button:Play', 'editor-save-button:Save page' ],
        'phone: position only - same buttons, order and words, no restructure' );
    is( $p->{barP}, 'sticky', 'phone: sticky, not fixed' );
    is( $p->{barKids}, 2, 'phone: same two bar groups, no second row of chrome' );
    ok( $p->{caret} && near( $p->{caret}{bar}{t}, 0 ) && $p->{caret}{ta}{t} >= $p->{caret}{bar}{b} - 2,
        'phone: focused caret block never hidden under the taller phone bar' );
    ok( $p->{siv} && near( $p->{siv}{bar}{t}, 0 ) && $p->{siv}{blk}{t} >= $p->{siv}{bar}{b} - 2,
        'phone: block scrolled into view lands below the bar' );
    ok( $p->{barB}{h} == $p->{bar0}{h}
          && $p->{play}{w} == $p->{play0}{w} && $p->{play}{h} == $p->{play0}{h}
          && $p->{save}{w} == $p->{save0}{w} && $p->{save}{h} == $p->{save0}{h}
          && near( $p->{play}{t}, $p->{save}{t} )
          && $p->{play}{r} <= $p->{save}{l} + 2,
        'phone: position only - bar height and button sizes unchanged, buttons one row, no shrink or wrap' );

    my ( $rc, $root_html ) = get('/');
    my $r = $rc == 200 ? render( $root_html, '1280,500', 'root' ) : undef;
    ok( $r && $r->{scrollY} > 0 && near( $r->{barB}{t}, 0 ),
        'root editor: bar sticky over the chrome strip too, not only the named route' );

    my $s = render( $short_html, '1280,1400', 'short' );
    ok( $s, 'short: real render measured' ) or skip 'short render failed', 3;
    ok( near( $s->{bar0}{t}, 0 ) && near( $s->{rail0}{t}, $s->{bar0}{b} )
          && $s->{railSH} <= $s->{railCH} + 1,
        'short page: chrome in its standing place, rail does not scroll' );
    ok( $s->{rail0}{h} < $s->{vh} - $s->{bar0}{h},
        'short page: rail keeps its content height, never stretched to the viewport' );
    my $sp = render( $short_html, '500,900', 'short phone' );
    ok( $sp && $sp->{vw} == 500 && near( $sp->{bar0}{t}, 0 )
          && $sp->{barP} eq 'sticky' && $sp->{railP} ne 'sticky' && $sp->{railP} ne 'fixed'
          && $sp->{rail0}{t} > $sp->{form0}{t},
        'short phone: bar in its standing place, rail standing after the form' );

    # Hostile round: a realistic long page title wraps the bar
    # taller than any number derived from a short page. The
    # rail must never stick underneath the real bar, and a
    # block scrolled into view must land below it, at the
    # desktop breakpoint and on the phone alike. Outcome only:
    # how the bar keeps a knowable height is the design's.
    my ( $ltc, $lt_html ) = get('/app/longtitle743/edit');
    my $ld = $ltc == 200 ? render( $lt_html, '901,600', 'long title 901' ) : undef;
    diag( 'long title 901 bar h=' . ( $ld ? $ld->{barB}{h} : '?' )
          . ' rail t=' . ( $ld ? $ld->{railB}{t} : '?' ) );
    ok( $ld && $ld->{vw} == 901 && near( $ld->{barB}{t}, 0 )
          && $ld->{railP} eq 'sticky' && $ld->{railB}{t} >= $ld->{barB}{b} - 2
          && $ld->{railB}{t} <= $ld->{barB}{b} + 2,
        'long title 901px: rail sticks exactly under the real bar, never beneath it' );
    my $lp = $ltc == 200 ? render( $lt_html, '500,600', 'long title phone' ) : undef;
    diag( 'long title phone bar h=' . ( $lp ? $lp->{barB}{h} : '?' )
          . ' siv blk t=' . ( $lp && $lp->{siv} ? $lp->{siv}{blk}{t} : '?' ) );
    ok( $lp && $lp->{vw} == 500 && near( $lp->{barB}{t}, 0 )
          && $lp->{siv} && $lp->{siv}{blk}{t} >= $lp->{siv}{bar}{b} - 2
          && $lp->{play}{t} >= 0,
        'long title phone: block scrolled into view lands below the real bar, Play in reach' );
}

done_testing();

__END__

=head1 NAME

t/1270-issue743-sticky-editor.t - pins for the sticky editor top bar and the desktop rail scrolling its own column

=head1 PURPOSE

Pin in a real Chromium render that Play and Save stay in reach
at the bottom of a long editor page, that the desktop rail
sticks exactly under the real bar and scrolls its own column
with first and last entries reachable, that focused and
scrolled-into-view blocks never land under the bar, that the
phone change is position only, that print puts the chrome back
in flow whole, and that this browser test never ships in the
CPAN release.

=head1 WHY IT EXISTS

Issue 743: on a long page the top bar scrolled away and the
rail with it, so Play, Save and the block list were out of
reach exactly where the work is. Geometry judged from CSS
text alone greens bars a person cannot use, so the served
editor is rendered whole and measured.

=head1 WHEN TO USE

Run when the editor stylesheet, top bar, rail, workspace
layout or print rules change, and as part of the issue 743
branch proof on a leg carrying Chromium.

=head1 HOW TO USE

Run it with prove from the repository root. It finds Chromium
through DD_743_BROWSER or the PATH names; without one the
render cells skip named, never passes. Excluded from the CPAN
release in MANIFEST.SKIP and dist.ini.

=head1 WHAT USES IT

The issue 743 test branch, and the branch proofs that run the
t/ suite on a Chromium leg.

=head1 EXAMPLES

    prove -Ilib t/1270-issue743-sticky-editor.t

=cut
