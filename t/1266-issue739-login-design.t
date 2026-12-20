#!/usr/bin/env perl

use strict;
use warnings;

use Encode qw(encode_utf8 is_utf8);
use File::Temp qw(tempdir);
use Test::More;

use lib 'lib';

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

# Issue 739: the helper login page in the approved design, a failed
# login unmistakable, the username kept, the right field focused.
# Everything is judged on the real roads: the outsider 401 challenge
# and real POST /login submissions through the application. Class
# names and stylesheet layout are the implementer's; the small CSS
# reader below resolves the declarations that actually reach each
# element (tag, class, id, inline style, and :focus rules) and the
# pins quote Ada's approved mock values against those.

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
chdir $home or die "Unable to chdir to $home: $!";

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
my $config   = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $auth     = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $app      = Developer::Dashboard::Web::App->new(
    auth => $auth, config => $config, pages => $store, sessions => $sessions,
);

$auth->add_user( username => 'helper739', password => 'Right-Pass-739!' );

sub drain {
    my ($body) = @_;
    return defined $body ? $body : '' if ref($body) ne 'HASH' || ref( $body->{stream} ) ne 'CODE';
    my $out = '';
    $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
    return $out;
}

sub urlenc {
    my ($s) = @_;
    $s = encode_utf8($s);
    $s =~ s/([^A-Za-z0-9_.-])/sprintf '%%%02X', ord $1/ge;
    return $s;
}

sub post_login {
    my (%form) = @_;
    my $body = join '&', map { urlenc($_) . '=' . urlenc( $form{$_} ) } sort keys %form;
    my $res = $app->handle(
        path => '/login', method => 'POST', body => $body,
        remote_addr => '203.0.113.7', headers => { host => 'helper739.test' },
    );
    return ( $res->[0], drain( $res->[2] ), $res );
}

# --- a small, honest CSS reader ---------------------------------------
sub _norm {
    my ($v) = @_;
    $v = lc $v;
    $v =~ s/\s+/ /g;
    $v =~ s/\A //; $v =~ s/ \z//;
    $v =~ s/\bwhite\b/#ffffff/g;
    $v =~ s/#fff(?![0-9a-f])/#ffffff/g;
    $v =~ s/\bbold\b/700/g;
    return $v;
}

sub _decls {
    my ($text) = @_;
    my %d;
    for my $pair ( split /;/, $text ) {
        next if $pair !~ /\A\s*([a-z-]+)\s*:\s*(.+?)\s*\z/s;
        my ( $prop, $value ) = ( $1, _norm($2) );
        # background and background-color are one judgement, in the
        # order written, within a rule and across rules alike.
        $prop = 'background' if $prop eq 'background-color';
        $d{$prop} = $value;
    }
    return \%d;
}

# Fail closed, no cascade engine: this reader judges only single
# compound selectors (tag or *, classes, ids, an optional trailing
# :focus) with plain declarations. Anything it cannot judge --
# at-rules (so no media rule can hide a phone design the base pins
# green; the max-width card must stand without one), !important,
# other pseudos, attribute selectors, combinators or ancestor
# selectors whose nesting is unproven, var()/calc() and friends,
# custom properties, unparseable text -- is a named fault the page
# reds on, never silently skipped or miscounted. The implementer
# styles this one small page inside that shape.
sub _selector_ok {
    my ($selector) = @_;
    return $selector =~ /\A(?:[a-zA-Z][a-zA-Z0-9-]*|\*)?(?:[.#][A-Za-z0-9_-]+)*(?::focus)?\z/
      && $selector ne '';
}

sub _css_blocks {
    my ($html) = @_;
    my @blocks;
    while ( $html =~ m{<style>(.*?)</style>}gs ) {
        my $css = $1;
        # A space, never empty: ma/**/in is two identifiers in a
        # browser, and joining it here would invent a main rule.
        $css =~ s{/\*.*?\*/}{ }gs;
        push @blocks, $css;
    }
    return @blocks;
}

# One check for stylesheet and inline declarations alike. Uppercase
# or escaped properties, entities, and sub-properties of a judged
# shorthand (margin-top after margin, outline-width after outline;
# border-radius and background-color are judged themselves) are
# faults, as are font and all, which subsume judged longhands. No
# lawful need for any of them on this one page; occlusion and other
# visual killer properties stay the Ada eyeball gate's, named.
sub _decl_faults {
    my ( $text, $where ) = @_;
    my @faults;
    push @faults, "$where !important"       if $text =~ /!/;
    push @faults, "$where var/calc/env/attr" if $text =~ /\b(?:var|calc|env|attr)\s*\(/i;
    push @faults, "$where custom property"   if $text =~ /--[\w-]+\s*:/;
    push @faults, "$where escape or entity"  if $text =~ /\\|&/;
    for my $pair ( split /;/, $text ) {
        next if $pair =~ /\A\s*\z/;
        if ( $pair !~ /\A\s*([a-z-]+)\s*:\s*\S.*?\s*\z/s ) {
            push @faults, "$where unjudgeable declaration '$pair'";
            next;
        }
        my $prop = $1;
        push @faults, "$where unjudged sub-property '$prop'"
          if $prop =~ /\A(?:margin|padding|outline)-/
          || ( $prop =~ /\Aborder-/     && $prop ne 'border-radius' )
          || ( $prop =~ /\Abackground-/ && $prop ne 'background-color' )
          || $prop eq 'font'
          || $prop eq 'all';
    }
    return @faults;
}

sub css_faults {
    my ($html) = @_;
    my @faults;
    # The style block must be the screen stylesheet itself: a bare
    # <style> only, never media="print", a plain-text type, a block
    # inside an HTML comment or a template the browser leaves inert.
    my @style_tags = $html =~ /(<style\b[^>]*>)/gi;
    push @faults, 'style block is not a bare <style>' if grep { $_ ne '<style>' } @style_tags;
    push @faults, 'HTML comment' if $html =~ /<!--/;
    push @faults, 'template'     if $html =~ /<template\b/i;
    my @blocks = _css_blocks($html);
    push @faults, 'style block unclosed or miscounted' if @style_tags != @blocks;
    for my $css (@blocks) {
        push @faults, 'at-rule' if $css =~ /\@/;
        my $rest = $css;
        while ( $rest =~ s/\A\s*([^{}]+)\{([^{}]*)\}//s ) {
            my ( $selectors, $body ) = ( $1, $2 );
            for my $selector ( split /,/, $selectors ) {
                $selector =~ s/\A\s+|\s+\z//g;
                push @faults, "unjudgeable selector '$selector'" if !_selector_ok($selector);
            }
            push @faults, _decl_faults( $body, 'stylesheet' );
        }
        push @faults, 'unparseable stylesheet text' if $rest =~ /\S/;
    }
    # Inline style is judged whole or faults: exactly one
    # double-quoted style attribute per element (single-quoted,
    # unquoted and duplicate attributes are invisible to the reader
    # and live in a browser), declarations through the same check.
    ( my $tags_html = $html ) =~ s{<style>.*?</style>}{}gs;
    while ( $tags_html =~ /(<[a-zA-Z][^>]*>)/g ) {
        my $tag   = $1;
        my @names = $tag =~ /(?:\s|\/)(style)(?=[\s=\/>])/gi;
        next if !@names;
        my @quoted = $tag =~ /\sstyle\s*=\s*"([^"]*)"/gi;
        if ( @names != 1 || @quoted != 1 ) {
            push @faults, 'inline style is not one double-quoted attribute';
            next;
        }
        push @faults, _decl_faults( $quoted[0], 'inline' );
    }
    return \@faults;
}

sub _rules {
    my ($html) = @_;
    my @rules;
    for my $css ( _css_blocks($html) ) {
        while ( $css =~ /([^{}]+)\{([^{}]*)\}/g ) {
            my ( $selectors, $body ) = ( $1, $2 );
            for my $selector ( split /,/, $selectors ) {
                $selector =~ s/\A\s+|\s+\z//g;
                # An unjudgeable selector counts for nothing here and
                # reds in css_faults; it can never carry a mock value.
                next if !_selector_ok($selector);
                push @rules, [ $selector, _decls($body), scalar @rules ];
            }
        }
    }
    return \@rules;
}

sub _attrs {
    my ($tag) = @_;
    my %a;
    $a{ lc $1 } = defined $2 ? $2 : '' while $tag =~ /([a-zA-Z-]+)(?:\s*=\s*"([^"]*)")?/g;
    return \%a;
}

# Declarations reaching one element, simple specificity first (ids,
# then classes and :focus, then tag), source order inside one
# specificity, inline style last.
sub style_of {
    my ( $html, $tag_html, %opt ) = @_;
    return {} if !defined $tag_html;
    my ($tag) = $tag_html =~ /\A<\s*([a-zA-Z0-9]+)/;
    my $attrs = _attrs( substr $tag_html, length($tag) + 1 );
    my %class = map { $_ => 1 } split /\s+/, ( $attrs->{class} || '' );
    my @matching;
    for my $rule ( @{ _rules($html) } ) {
        my ( $selector, $decls, $order ) = @$rule;
        my $focus = $selector =~ s/:focus\z// ? 1 : 0;
        # Focused, the base rules stand too and :focus joins them by
        # specificity; inline style below still wins, as in a browser.
        next if $focus && !$opt{focus};
        my $ok = 1;
        my ( $ids, $classes, $tags ) = ( 0, $focus, 0 );
        if ( $selector =~ /\A([a-zA-Z][a-zA-Z0-9-]*|\*)/ ) {
            $ok = 0 if $1 ne '*' && lc $1 ne lc $tag;
            $tags = 1 if $1 ne '*';
        }
        while ( $selector =~ /\.([A-Za-z0-9_-]+)/g ) { $ok = 0 if !$class{$1}; $classes++ }
        while ( $selector =~ /#([A-Za-z0-9_-]+)/g )  { $ok = 0 if ( $attrs->{id} || '' ) ne $1; $ids++ }
        next if !$ok;
        push @matching, [ [ $ids, $classes, $tags ], $order, $decls ];
    }
    my %out;
    for my $m (
        sort {
            $a->[0][0] <=> $b->[0][0]
              || $a->[0][1] <=> $b->[0][1]
              || $a->[0][2] <=> $b->[0][2]
              || $a->[1] <=> $b->[1]
        } @matching
      )
    {
        $out{$_} = $m->[2]{$_} for keys %{ $m->[2] };
    }
    if ( $attrs->{style} ) {
        my $inline = _decls( $attrs->{style} );
        $out{$_} = $inline->{$_} for keys %$inline;
    }
    return \%out;
}

sub decl_is {
    my ( $style, $prop, $want, $name ) = @_;
    is( $style->{$prop}, $want, $name );
}

sub decl_has {
    my ( $style, $prop, $name, @tokens ) = @_;
    my $v = $style->{$prop} || '';
    my @missing = grep { index( $v, $_ ) < 0 } @tokens;
    ok( $v ne '' && !@missing, $name ) or diag "$prop is '$v', missing: @missing";
}

sub tag_for {
    my ( $html, $re ) = @_;
    return $html =~ /($re)/s ? $1 : undef;
}

sub input_tag {
    my ( $html, $name ) = @_;
    while ( $html =~ /(<input\b[^>]*>)/g ) {
        my $t = $1;
        return $t if $t =~ /\bname="\Q$name\E"/;
    }
    return undef;
}

sub autofocus_count {
    my ($html) = @_;
    my @tags = $html =~ /(<(?:input|button|select|textarea)\b[^>]*>)/g;
    return scalar grep { /\bautofocus\b/ } @tags;
}

# Tags and attribute names as a browser reads them, for the
# credential boundary. Tag and attribute names are never
# entity-decoded, so a literal case-folded read is the whole
# spelling space; what must not be missed is the punctuation -
# a slash before an attribute, tabs and newlines, a missing space
# after a quoted value, a > inside a quoted value, single-quoted
# and unquoted values. Values are consumed and never judged, so a
# banned word inside a value or the stylesheet is not an attribute.
# A leading = starts an attribute whose name includes it, as in a
# browser, so the ordinary live attributes after it are still read;
# and a tag this loop cannot consume whole - one that never closes,
# an unterminated quoted value, any remainder it cannot read - is a
# named fault, never a tag ended silently with the rest discarded.
sub page_tags {
    my ($html) = @_;
    $html =~ s{<style>.*?</style>}{}gsi;
    my ( @tags, @faults );
    while ( $html =~ m{<(/?)([A-Za-z][^\t\n\f\r />]*)}g ) {
        my ( $closing, $name ) = ( $1, lc $2 );
        my $rest = substr( $html, pos($html) );
        my @attrs;
        my $closed = 0;
        while ( length $rest ) {
            $rest =~ s{\A[\t\n\f\r /]+}{};
            if ( length $rest && substr( $rest, 0, 1 ) eq '>' ) { $closed = 1; last }
            last if !length $rest;
            if ( $rest !~ s{\A(=?[^\t\n\f\r /=>]+|=)}{} ) {
                push @faults, "$name tag holds a remainder the pins cannot read";
                last;
            }
            push @attrs, lc $1;
            if ( $rest =~ s{\A[\t\n\f\r ]*=[\t\n\f\r ]*}{} ) {
                if ( $rest =~ /\A["']/ ) {
                    if ( $rest !~ s{\A"[^"]*"}{} && $rest !~ s{\A'[^']*'}{} ) {
                        push @faults, "$name tag holds an unterminated quoted value";
                        $rest = '';
                        last;
                    }
                }
                else { $rest =~ s{\A[^\t\n\f\r >]*}{} }
            }
        }
        push @faults, "$name tag never closes" if !$closed;
        push @tags, [ $name, $closing, \@attrs ];
        # Resume after this tag, never inside one of its values.
        pos($html) = length($html) - length($rest);
    }
    return ( \@tags, \@faults );
}

sub standalone {
    my ( $html, $where ) = @_;
    unlike( $html, qr/<script\b/i,          "$where: no JavaScript" );
    unlike( $html, qr/<link\b|\@import|url\s*\(/i, "$where: no external stylesheet or asset" );
    unlike( $html, qr/\b(?:src|href)\s*=\s*"(?:https?:)?\/\//i, "$where: nothing fetched from another origin" );
    unlike( $html, qr/(?:\s|\/)on[a-z]+\s*=/i, "$where: no inline event handler, slash-spelled either" );
    # The credential boundary, structural and whole: one form, no
    # base to re-root its action, no attribute that retargets,
    # re-methods, re-encodes or pings the submission, and no
    # http-equiv at all, so an entity-spelled refresh has no road.
    # The standing page needs none of these - charset and viewport
    # meta, one form - so the refusal is satisfiable, not a trap.
    my ( $tags, $tag_faults ) = page_tags($html);
    my @tags = @{$tags};
    is_deeply( $tag_faults, [], "$where: every tag is consumed whole, none ended silently" );
    is( scalar( grep { $_->[0] eq 'form' && !$_->[1] } @tags ), 1,
        "$where: exactly one form on the page" );
    is( scalar( grep { $_->[0] eq 'base' } @tags ), 0,
        "$where: no base to re-root the form action" );
    my %banned = map { $_ => 1 }
        qw(form formaction formmethod formenctype formtarget ping http-equiv);
    is_deeply( [ grep { $banned{$_} } map { @{ $_->[2] } } @tags ], [],
        "$where: nothing overrides where or how the credentials go, no http-equiv" );
    unlike( $html, qr/javascript\s*:/i,     "$where: no javascript: URL" );
    unlike( $html, qr/\b(?:src|srcset|poster)\s*=/i, "$where: no src of any origin" );
    unlike( $html, qr/<(?:img|iframe|object|embed|video|audio|source|track)\b/i,
        "$where: no embedded asset element" );
    is_deeply( css_faults($html), [], "$where: the stylesheet stands inside what the pins can judge" );
    my ($form) = $html =~ m{<form method="post" action="/login">(.*?)</form>}s;
    my @all = $html =~ /<(?:input|button)\b/g;
    my @in  = ( $form || '' ) =~ /<(?:input|button)\b/g;
    ok( $form && @in == @all && @in >= 4,
        "$where: every input and the button stand inside the pinned form" );
}

# --- the plain page, through the outsider challenge ------------------
my $plain_res = $app->handle(
    path => '/app/welcome', remote_addr => '127.0.0.1', headers => { host => 'helper739.test' },
);
my $plain = drain( $plain_res->[2] );
is( $plain_res->[0], 401, 'premise: the outsider is challenged with the login page' );
like( $plain, qr/Helper access requires login\./, 'plain wording kept' );
unlike( $plain, qr/role="alert"/, 'the plain page shows no failure box' );
unlike( $plain, qr/Invalid username or password/, 'the plain page claims no failure' );

like( $plain, qr/<html lang="en">/, 'lang kept' );
like( $plain, qr/<title>Developer Dashboard Login<\/title>/, 'title kept' );
like( $plain, qr/name="viewport" content="width=device-width, initial-scale=1"/, 'viewport kept, phone included' );
like( $plain, qr/<form method="post" action="\/login">/, 'form method and action kept' );
like( $plain, qr/<label\b[^>]*\bfor="username"[^>]*>Username<\/label>/, 'username label wired' );
like( $plain, qr/<label\b[^>]*\bfor="password"[^>]*>Password<\/label>/, 'password label wired' );

my $hidden = input_tag( $plain, 'redirect_to' );
ok( $hidden && $hidden =~ /type="hidden"/, 'hidden redirect_to kept' );
my $user_tag = input_tag( $plain, 'username' );
my $pass_tag = input_tag( $plain, 'password' );
ok( $user_tag && $user_tag =~ /autocomplete="username"/,          'autocomplete username kept' );
ok( $pass_tag && $pass_tag =~ /autocomplete="current-password"/,  'autocomplete current-password kept' );
ok( $pass_tag && $pass_tag =~ /type="password"/, 'the password field stays a password field' );
unlike( $pass_tag || '', qr/\bvalue=/, 'the password field carries no value, plain' );

# Legacy design gone, approved design on the elements it belongs to.
unlike( $plain, qr/Georgia|#f6efe4|#fffdf8|#ddd3c2|max-width:\s*520px/i, 'no legacy cream Georgia design stands' );

my $header = tag_for( $plain, qr/<header\b[^>]*>/ );
ok( $header, 'a header bar stands' );
like( $plain, qr/<header\b[^>]*>(?:(?!<\/header>).)*Developer Dashboard/s, 'the header names Developer Dashboard' );
my $hs = style_of( $plain, $header );
decl_has( $hs, 'background', 'header bar is the approved dark', '#16212e' );
decl_is( $hs, 'color', '#ffffff', 'header text white' );
decl_is( $hs, 'font-weight', '700', 'header text bold' );
decl_is( $hs, 'padding', '16px 20px', 'header padding as mocked' );

like( $plain, qr/<h1\b[^>]*>\s*Login\s*<\/h1>/, 'the heading under the header is Login' );
ok( index( $plain, '</header>' ) >= 0 && index( $plain, '</header>' ) < index( $plain, 'Login</h1>' ),
    'the Login heading stands under the header, not inside it' );

my $body_s = style_of( $plain, tag_for( $plain, qr/<body\b[^>]*>/ ) );
decl_has( $body_s, 'background', 'body background as mocked', '#f7f9fb' );
decl_is( $body_s, 'color', '#1c2733', 'body text as mocked' );
like( $body_s->{'font-family'} || '', qr/(?:-apple-system|system-ui)/, 'a system sans stack' );
like( $body_s->{'font-family'} || '', qr/sans-serif/, 'the stack ends in sans-serif' );

my $main = tag_for( $plain, qr/<main\b[^>]*>/ );
my $ms = style_of( $plain, $main );
decl_is( $ms, 'max-width', '380px', 'card width as mocked' );
decl_is( $ms, 'margin', '60px auto', 'card margin as mocked' );
decl_has( $ms, 'background', 'card white', '#ffffff' );
decl_has( $ms, 'border', 'card border as mocked', '1px', 'solid', '#d5dde5' );
decl_is( $ms, 'border-radius', '12px', 'card radius as mocked' );
decl_is( $ms, 'padding', '24px', 'card padding as mocked' );

for my $field (qw(username password)) {
    my $label = tag_for( $plain, qr/<label\b[^>]*\bfor="$field"[^>]*>/ );
    decl_is( style_of( $plain, $label ), 'font-size', '13px', "the $field label 13px as mocked" );
    my $tag = $field eq 'username' ? $user_tag : $pass_tag;
    my $is  = style_of( $plain, $tag );
    decl_is( $is, 'padding', '10px', "the $field input padding as mocked" );
    decl_has( $is, 'border', "the $field input border as mocked", '1px', 'solid', '#b9c7d6' );
    decl_is( $is, 'border-radius', '8px', "the $field input radius as mocked" );
    my $fs = style_of( $plain, $tag, focus => 1 );
    decl_has( $fs, 'outline', "the $field focus outline, 2px in the dashboard blue", '2px', 'solid', '#2273c2' );
    unlike( $fs->{outline} || '', qr/\bnone\b/, "the $field focus is never outlined away" );
}

my $button = tag_for( $plain, qr/<button\b[^>]*>/ );
like( $plain, qr/<button\b[^>]*\btype="submit"[^>]*>\s*Login\s*<\/button>/,
    'the button really submits and says Login' );
my $bs = style_of( $plain, $button );
decl_has( $bs, 'background', 'button in the dashboard blue', '#2273c2' );
decl_is( $bs, 'color', '#ffffff', 'button text white' );
decl_is( $bs, 'border-radius', '8px', 'button radius as mocked' );
decl_is( $bs, 'padding', '11px 18px', 'button padding as mocked' );
decl_is( $bs, 'font-weight', '600', 'button weight as mocked' );

ok( $user_tag && $user_tag =~ /\brequired\b/, 'username required, client side' );
ok( $pass_tag && $pass_tag =~ /\brequired\b/, 'password required, client side' );
is( autofocus_count($plain), 1, 'exactly one autofocus on the plain page' );
ok( $user_tag && $user_tag =~ /\bautofocus\b/, 'the plain page focuses the username' );
standalone( $plain, 'plain page' );

# --- a failed login, the real submission -----------------------------
my $wrong_pw = 'Wrong-739-"><script>alert(1)</script>';
my ( $fcode, $failed, $fres ) = post_login(
    username => 'helper739', password => $wrong_pw, redirect_to => '/app/welcome',
);
is( $fcode, 401, 'a wrong password still answers 401' );
my $alert = tag_for( $failed, qr/<[a-z]+\b[^>]*role="alert"[^>]*>/ );
ok( $alert, 'the failure stands in an alert box' );
like( $failed, qr/role="alert"[^>]*>\s*Invalid username or password\.\s*</,
    'the alert carries the exact existing wording and nothing else' );
is( scalar( () = $failed =~ /Invalid username or password\./g ), 1, 'the failure is said once' );
unlike( $failed, qr/Helper access requires login/, 'the failure page is not the plain page in disguise' );
my $as = style_of( $failed, $alert );
decl_has( $as, 'background', 'alert background as mocked', '#fdecec' );
decl_has( $as, 'border', 'alert border as mocked', '1px', 'solid', '#e5a3a3' );
decl_is( $as, 'color', '#7a1f1f', 'alert text as mocked' );
decl_is( $as, 'padding', '10px 12px', 'alert padding as mocked' );
decl_is( $as, 'border-radius', '8px', 'alert radius as mocked' );

my $f_user = input_tag( $failed, 'username' );
my $f_pass = input_tag( $failed, 'password' );
ok( $f_user && $f_user =~ /\bvalue="helper739"/, 'the submitted username is kept in the field' );
unlike( $f_pass || '', qr/\bvalue=/, 'the password field carries no value, failed' );
is( index( $failed, $wrong_pw ), -1, 'the submitted password is nowhere in the response' );
is( index( $failed, 'Wrong-739-' ), -1, 'not even a fragment of it' );
is( index( $failed, 'Right-Pass-739!' ), -1, 'and the real password never appears either' );
is( autofocus_count($failed), 1, 'exactly one autofocus on failure' );
ok( $f_pass && $f_pass =~ /\bautofocus\b/, 'failure with a kept username focuses the password' );
ok( input_tag( $failed, 'redirect_to' ) =~ m{value="/app/welcome"}, 'the redirect target survives the failure' );
standalone( $failed, 'failure page' );

# No enumeration: unknown user and wrong password are one page apart
# from the username the visitor themselves typed.
my ( $ucode, $unknown, $ures ) = post_login(
    username => 'unknown39', password => $wrong_pw, redirect_to => '/app/welcome',
);
is( $ucode, 401, 'an unknown user answers the same 401' );
is( $ures->[1], $fres->[1], 'the same content type' );
( my $f_norm = $failed )  =~ s/helper739/USER739/g;
( my $u_norm = $unknown ) =~ s/unknown39/USER739/g;
is( $u_norm, $f_norm, 'unknown user and wrong password are byte-identical apart from the typed username' );
is_deeply( $ures->[3] || {}, $fres->[3] || {},
    'and their response headers are identical whole, no header tells them apart' );
ok( !grep( { lc $_ eq 'set-cookie' } keys %{ $fres->[3] || {} } ),
    'a failure sets no cookie, in any header case' );

# Hostile usernames are kept, escaped for the attribute exactly, and
# cannot break out of the field. The password rides along unique.
for my $case (
    [ 'a"b',                        'a&quot;b',                 'a double quote' ],
    [ "a'b",                        undef,                      'a single quote' ],
    [ '<script>alert(739)</script>', '&lt;script&gt;alert(739)&lt;/script&gt;', 'a script-shaped name' ],
    [ 'a&b&amp;c',                  'a&amp;b&amp;amp;c',        'ampersands, escaped once each' ],
    [ '"><img src=x onerror=739>',  '&quot;&gt;&lt;img src=x onerror=739&gt;', 'a breakout attempt' ],
) {
    my ( $name, $escaped, $what ) = @$case;
    my ( $code, $html ) = post_login( username => $name, password => 'Hostile-Pw-739!', redirect_to => '/' );
    is( $code, 401, "$what: still the generic failure" );
    my $tag = input_tag( $html, 'username' );
    if ( defined $escaped ) {
        ok( $tag && index( $tag, qq{value="$escaped"} ) >= 0, "$what: kept, escaped exactly" )
          or diag $tag || 'no username tag';
    }
    else {
        ok( $tag && ( index( $tag, q{value="a'b"} ) >= 0 || index( $tag, 'value="a&#39;b"' ) >= 0 || index( $tag, 'value="a&apos;b"' ) >= 0 ),
            "$what: kept inside the quoted attribute" ) or diag $tag || 'no username tag';
    }
    unlike( $html, qr/<script\b|<img\b/i, "$what: no markup injected" );
    is( index( $html, 'Hostile-Pw-739!' ), -1, "$what: the password is absent" );
    is( autofocus_count($html), 1, "$what: exactly one autofocus" );
}

# A non-ASCII username survives the POST decode road exact, as UTF-8.
my $unicode_name = "caf\x{e9}-\x{7528}\x{6236}739";
my ( $ncode, $nhtml ) = post_login( username => $unicode_name, password => 'Wrong-739!', redirect_to => '/' );
is( $ncode, 401, 'a non-ASCII username still the generic failure' );
my $nbytes = is_utf8($nhtml) ? encode_utf8($nhtml) : $nhtml;
ok( index( $nbytes, encode_utf8(qq{value="$unicode_name"}) ) >= 0,
    'the non-ASCII username is kept exact, no mojibake and no loss' );

# Empty and missing fields: required is the browser's courtesy, the
# server refusal stands generic, and focus goes to the empty username.
my ( $ecode, $empty ) = post_login( username => '', password => '', redirect_to => '/' );
is( $ecode, 401, 'empty fields refused by the server still' );
like( $empty, qr/role="alert"[^>]*>\s*Invalid username or password\./, 'the empty refusal is the same generic failure' );
is( autofocus_count($empty), 1, 'exactly one autofocus with no username' );
ok( input_tag( $empty, 'username' ) =~ /\bautofocus\b/, 'failure with no username focuses the username' );
my ( $mcode, $missing ) = post_login( redirect_to => '/' );
is( $mcode, 401, 'missing fields refused the same way' );
like( $missing, qr/Invalid username or password\./, 'missing fields, generic wording' );

# A username with no password keeps the name and focuses the password.
my ( undef, $nopw ) = post_login( username => 'helper739', password => '', redirect_to => '/' );
ok( input_tag( $nopw, 'username' ) =~ /value="helper739"/, 'the name is kept when only the password is missing' );
ok( input_tag( $nopw, 'password' ) =~ /\bautofocus\b/, 'and the password takes the focus' );

# The failure is a structured fact, never a string match: the same
# words handed over as an ordinary message make no alert box, and an
# ordinary message is still shown, escaped.
my $words = $auth->login_page( message => 'Invalid username or password.', redirect_to => '/' );
unlike( $words, qr/role="alert"/, 'the failure words alone mint no alert: the caller says it failed' );
my $custom = $auth->login_page( message => 'Back <soon> & "quoted"', redirect_to => '/' );
like( $custom, qr/Back &lt;soon&gt; &amp; /, 'an ordinary message is shown, escaped at least as strongly as master' );
unlike( $custom, qr/role="alert"/, 'an ordinary message is no failure' );

# Redirect validation untouched: a foreign target never rides the form.
my ( undef, $evil ) = post_login(
    username => 'helper739', password => 'Wrong-739!', redirect_to => 'https://evil739.test/steal',
);
unlike( $evil, qr/evil739/, 'a foreign redirect target is refused, failure or not' );

# And the road still works: the right password logs in, session and
# redirect as before, no page and no password in the answer.
my ( $ocode, $obody, $ores ) = post_login(
    username => 'helper739', password => 'Right-Pass-739!', redirect_to => '/app/welcome',
);
is( $ocode, 302, 'the right password still logs in' );
is( ( $ores->[3] || {} )->{Location}, '/app/welcome', 'to the page that was asked for' );
like( ( $ores->[3] || {} )->{'Set-Cookie'} || '', qr/\S/, 'with a session cookie' );
is( index( $obody, 'Right-Pass-739!' ), -1, 'the password is absent from success too' );

done_testing();

__END__

=pod

=head1 NAME

t/1266-issue739-login-design.t - the helper login page design, failure box, kept username and focus

=head1 PURPOSE

Pins issue 739 on the real roads: the outsider 401 challenge and real
C<POST /login> submissions. The approved mock values are judged on the
declarations that actually reach each element, so class names stay the
implementer's; the failure is an alert box with the exact existing
wording; the typed username is kept and escaped exactly; exactly one
field is focused in every state; and the security contract stands
whole - one generic failure byte-identical for an unknown user and a
wrong password apart from the typed name, the password nowhere in any
response, foreign redirects refused, the right password still logging
in, and no JavaScript or external asset on the page.

=head1 WHY IT EXISTS

Ada's pass 38 measured the failed login 99.845 percent identical to
the plain page, the username discarded and nothing focused, on a
legacy cream page unlike the rest of the dashboard. Michael ruled the
approved design into 6.59. An Auth surface reskin is exactly where an
enumeration leak, an echoed password or an attribute breakout hides,
so the design pins and the security pins stand in one file.

=head1 WHEN TO USE

Use this file when changing C<login_page>, its callers in the web
application, helper verification, or the login route.

=head1 HOW TO USE

Run C<prove -lv t/1266-issue739-login-design.t> while iterating, then
keep it green under C<prove -lr t>. The Ada eyeball comparison is a
separate gate; these pins judge the markup and the contract. The proof
pack names the auth neighbours whole, including C<t/57-hunt-auth.t>
whose derivation-count cell judges verification timing, beside t/08,
t/123 and t/137; timing is that neighbour's, not re-pinned here.

=head1 WHAT USES IT

Developers during TDD and the repository test suite use this file to
keep the login page's design and its security contract together.

=head1 EXAMPLES

    prove -lv t/1266-issue739-login-design.t

=cut
