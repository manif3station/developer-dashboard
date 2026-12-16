# Issue 349: the design conformance harness for the Editor
# Workspace. The built page is served on a fixture home and judged
# against the checkable properties of the agreed design, as
# specified by the designer from the mock in
# design/issue349/spec-issue349-editor-workspace.json (Ada's
# specification, published on branch design/issue349-conformance-spec
# at fdc5b5ac; the design of record is Proposal 1, Editor Workspace,
# design/issue303/proposal-1-editor-workspace.html at 7326657d).
# A drift between the design and the built page fails this test,
# and the failure output names every difference - that output is
# the harness's report.
#
# Method: regions are identified by role (what the region is in
# the page - the section list, the block column, the guidance
# panel), never by the mock's class names. Each element's styling
# is resolved from the page's own inline stylesheet through a
# small cascade (specificity, source order, inline styles, and
# inheritance for the text properties), so a value counts only
# where it is actually applied to the element the design means -
# the gap the fragment pins in t/1107 cannot see. Two declared
# equivalences: a minmax(0, X) grid track reads as X, and colour
# and whitespace forms are normalised before comparison; nothing
# else is normalised away.
#
# Stated limits: the served document is judged as it stands,
# with one ruled exception - the centre column's present blocks
# are built by the page's own script, so they are judged on the
# page after its scripts run, the page the reader actually
# receives, through the script-executing read below (the Node
# driver t/lib/Local/conformance-render-driver.js under jsdom).
# Every other judgement keeps the served document as its
# evidence. The script-executing read is required for the gate:
# when it is not staged (no node, or jsdom not resolvable), the
# run fails as a named staging failure - never a skip that
# continues, and never phantom differences, because the present
# blocks are then not evaluated at all rather than judged
# against a document that does not carry them.
# Hover states and paint-level rendering are the eyeball step's,
# which keeps its place beside this harness and leaves its
# comparison as a filed artefact.
#
# The staged-drift section at the end proves the checker catches
# a planted drift: it mutates the served page and requires the
# checker to name the planted differences.
#
# Ruled exceptions: a difference a ruling has decided stands is
# encoded in @RULED_EXCEPTIONS below, named with its ruling, and
# is reported as accounted rather than counted as a failure. One
# stands today: the Play control in the top bar, ruled on this
# ticket's record and re-keyed on the composed specification.
# The harness passes when no difference is unaccounted, and a
# separate assertion keeps the exception itself observed
# standing, so it cannot quietly outlive the divergence it
# accounts.

use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

use FindBin qw($Bin);
use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::GoRoutine ();

use JSON::XS ();

use Developer::Dashboard::Auth;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

my $spec_path = File::Spec->catfile( $Bin, '..', 'design', 'issue349',
    'spec-issue349-editor-workspace.json' );
plan skip_all =>
  'the issue 349 conformance specification is not in this tree (installed tarball)'
  if !-f $spec_path;

my $spec = do {
    open my $fh, '<', $spec_path or die "Unable to read $spec_path: $!";
    local $/;
    JSON::XS->new->decode(<$fh>);
};

# ---------------------------------------------------------------------------
# Serving the built page, on the t/1107 fixture shape.

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
chdir $home or die "Unable to chdir to $home: $!";

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
my $config   = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $auth     = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $app      = Developer::Dashboard::Web::App->new(
    auth     => $auth,
    config   => $config,
    pages    => $store,
    sessions => $sessions,
);

sub _serve_fresh_page {
    my $r = $app->handle(
        path        => '/',
        remote_addr => '127.0.0.1',
        headers     => { host => '127.0.0.1' },
    );
    die "the fresh editor page did not serve (status $r->[0])" if $r->[0] != 200;
    my $body = $r->[2];
    if ( ref $body eq 'HASH' && ref $body->{stream} eq 'CODE' ) {
        my $out = '';
        $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
        $body = $out;
    }
    return $body;
}

# ---------------------------------------------------------------------------
# The script-executing read: the page after its scripts run, for
# the centre column's script-built present blocks (the ruling on
# this ticket's record). The driver runs the served page in jsdom
# and prints the rendered document; jsdom is staged outside the
# repository and resolved through DD_JSDOM_NODE_MODULES (a
# node_modules directory) or a node_modules beside the repository
# root. Unavailable staging returns undef, and the gate names
# that as a staging failure.

my $RENDER_DRIVER = File::Spec->catfile( $Bin, 'lib', 'Local',
    'conformance-render-driver.js' );

sub _find_node {
    # Both executable names are sought, node first: the suite
    # also runs natively on Windows, where the executable is
    # node.exe. A candidate must be a regular executable file.
    for my $dir ( File::Spec->path ) {
        for my $name ( 'node', 'node.exe' ) {
            my $candidate = File::Spec->catfile( $dir, $name );
            return $candidate if -f $candidate && -x $candidate;
        }
    }
    return undef;
}

# The page write is checked at both ends: a buffered print can
# report success while the close cannot finish the write, and
# the driver must never launch on a page file that is not
# whole.
sub _write_page {
    my ( $file, $html ) = @_;
    open my $fh, '>', $file or return 0;
    ( print {$fh} $html ) or return 0;
    close $fh or return 0;
    return 1;
}

my $LAST_RENDER_STATUS;

sub _last_render_status { return $LAST_RENDER_STATUS }

# The capture path is the error path with a suffix, never a
# rewritten basename: a basename rewrite can collapse two
# different directories' captures onto one relative name (the
# Windows path shape), and the native launcher appends, so a
# later render would read an earlier render's bytes.
sub _capture_path {
    my ($err_file) = @_;
    return $err_file . '.out';
}

sub _node_path {
    my $modules = $ENV{DD_JSDOM_NODE_MODULES};
    if ( !$modules ) {
        my $repo_modules = File::Spec->catfile( $Bin, '..', 'node_modules' );
        $modules = $repo_modules
          if -d File::Spec->catfile( $repo_modules, 'jsdom' );
    }
    return $modules;
}

# The render runs under a caller-side deadline covering the
# child's whole life - startup, the page script inside JSDOM
# construction, polling and output - because the driver's own
# limit covers only its polling. It launches through
# Developer::Dashboard::GoRoutine::spawn, the suite's
# sanctioned launch path (the guard at t/246 forbids a direct
# Perl fork anywhere in lib or t): spawn starts the child in
# its own process group with its output and error streams
# redirected to files by the native layer, the parent polls
# for exit, and a child that outlives the bound - including
# one that closed its output and lived on, where a pipe close
# once waited without a deadline - is terminated and
# collected. The returned status keeps the raw wait form the
# suite's pins read: the exit code in the high byte. An
# optional output file replaces the capture (the failed-write
# probe sends the driver's output to /dev/full through it).
sub _run_render {
    my ( $node, $driver, $page_file, $err_file, $deadline, $stdout_file ) = @_;
    $deadline //= 30;
    my $capture = $stdout_file // _capture_path($err_file);
    # A launch that cannot start throws from the native layer
    # rather than returning a false pid: catch it and carry
    # the error into the error file, so the render reports the
    # named staging failure instead of dying mid-test.
    my $pid = eval {
        Developer::Dashboard::GoRoutine::spawn(
            [ $node, $driver, $page_file ],
            { stdout => $capture, stderr => $err_file, process_group => 1 } );
    };
    if ( !$pid ) {
        my $launch_error = $@ || 'the launch returned no process';
        if ( open my $efh, '>', $err_file ) {
            print {$efh} "the render could not be launched: $launch_error";
            close $efh;
        }
        return ( undef, undef, 0 );
    }
    my $expiry = time() + $deadline;
    while ( !Developer::Dashboard::GoRoutine::process_exited($pid) ) {
        if ( time() >= $expiry ) {
            Developer::Dashboard::GoRoutine::terminate_process( $pid, 'TERM' );
            my $grace = time() + 2;
            while ( !Developer::Dashboard::GoRoutine::process_exited($pid)
                && time() < $grace ) {
                select undef, undef, undef, 0.05;
            }
            Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' )
              if !Developer::Dashboard::GoRoutine::process_exited($pid);
            Developer::Dashboard::GoRoutine::wait_process($pid);
            return ( undef, undef, 1 );
        }
        select undef, undef, undef, 0.05;
    }
    my $status = Developer::Dashboard::GoRoutine::wait_process($pid) << 8;
    return ( undef, $status, 0 ) if $stdout_file;
    my $out = '';
    if ( open my $ofh, '<', $capture ) {
        local $/;
        $out = <$ofh> // '';
    }
    return ( $out, $status, 0 );
}

sub _render_page {
    my ($html) = @_;
    $LAST_RENDER_STATUS = undef;
    my $node = _find_node();
    return undef if !$node;
    my $dir       = tempdir( CLEANUP => 1 );
    my $page_file = File::Spec->catfile( $dir, 'page.html' );
    return undef if !_write_page( $page_file, $html );
    my $modules = _node_path();
    local $ENV{NODE_PATH} = $modules if $modules;
    my $err_file = File::Spec->catfile( $dir, 'driver.err' );
    my ( $out, $status, $timed_out ) = _run_render( $node, $RENDER_DRIVER, $page_file, $err_file );
    $LAST_RENDER_STATUS = $status;
    if ( $timed_out || !defined $status || $status != 0 || !length( $out // '' ) ) {
        my $err = '';
        if ( open my $efh, '<', $err_file ) { local $/; $err = <$efh> // ''; }
        $err = 'the render exceeded its 30 second caller deadline'
          if $timed_out;
        diag("the script-executing read did not produce the rendered page: $err");
        return undef;
    }
    return $out;
}

# ---------------------------------------------------------------------------
# The stylesheet: rules in source order, @media blocks apart.

sub _parse_declarations {
    my ($text) = @_;
    my ( %decl, %imp, %pos );
    my $position = 0;
    for my $piece ( split /;/, $text ) {
        next if $piece !~ /:/;
        $position++;
        my ( $prop, $value ) = split /:/, $piece, 2;
        $prop =~ s/^\s+|\s+$//g;
        $value =~ s/^\s+|\s+$//g;
        # Declaration priority is part of the cascade, not of
        # the value: record it apart and strip the marker.
        my $important = ( $value =~ s/\s*!important\s*$//i ) ? 1 : 0;
        my $key = lc $prop;
        # An invalid font shorthand is dropped at parse, as
        # the browser drops it: it never enters the rule's
        # declarations, so it cannot displace a valid font
        # declared before it in the same rule.
        if ( $key eq 'font' ) {
            my @components = _font_components( _norm_value($value) );
            next if !@components;
        }
        # Duplicate declarations resolve as they are read: a
        # later normal declaration never displaces an important
        # one; among declarations of equal importance the later
        # value wins. The winning declaration's position is
        # kept: order within a rule is part of the cascade, so
        # a longhand and a shorthand in one rule are awarded to
        # the later of the two.
        if ( !exists $decl{$key} || $important >= ( $imp{$key} // 0 ) ) {
            $decl{$key} = $value;
            $imp{$key}  = $important;
            $pos{$key}  = $position;
        }
    }
    return ( \%decl, \%imp, \%pos );
}

sub _parse_rules {
    my ( $css, $media ) = @_;
    my @rules;
    $css =~ s{/\*.*?\*/}{}gs;
    my $pos = 0;
    while ( $pos < length $css ) {
        my $open = index( $css, '{', $pos );
        last if $open < 0;
        my $prelude = substr( $css, $pos, $open - $pos );
        $prelude =~ s/^\s+|\s+$//g;
        my $depth = 1;
        my $i     = $open + 1;
        while ( $i < length $css && $depth > 0 ) {
            my $ch = substr( $css, $i, 1 );
            $depth++ if $ch eq '{';
            $depth-- if $ch eq '}';
            $i++;
        }
        my $inner = substr( $css, $open + 1, $i - $open - 2 );
        if ( $prelude =~ /^\@media\s+(.*)$/si ) {
            # A nested media block carries the whole chain of
            # enclosing conditions, joined on the chain mark;
            # the rule stands only where every link applies.
            my $chain = defined $media ? $media . "\n@@\n" . $1 : $1;
            push @rules, _parse_rules( $inner, $chain );
        }
        elsif ( $prelude ne '' && $prelude !~ /^@/ ) {
            my ( $decl, $imp, $dpos ) = _parse_declarations($inner);
            for my $selector ( _split_selector_list($prelude) ) {
                $selector =~ s/^\s+|\s+$//g;
                next if $selector eq '' || $selector =~ /::/;
                push @rules,
                  { selector => $selector, decl => $decl, imp => $imp, pos => $dpos, media => $media };
            }
        }
        $pos = $i;
    }
    return @rules;
}

# ---------------------------------------------------------------------------
# The document: a small stack parser over the served body.

my %VOID = map { $_ => 1 } qw(area base br col embed hr img input link meta
  param source track wbr);

sub _parse_dom {
    my ($html) = @_;
    my $root = { tag => '#root', attrs => {}, children => [], text => '' };
    my @stack = ($root);
    my $pos   = 0;
    while ( $pos < length $html ) {
        my $lt = index( $html, '<', $pos );
        if ( $lt < 0 ) {
            _add_text( $stack[-1], substr( $html, $pos ) );
            last;
        }
        _add_text( $stack[-1], substr( $html, $pos, $lt - $pos ) ) if $lt > $pos;
        if ( substr( $html, $lt, 4 ) eq '<!--' ) {
            # A comment is consumed through its own close; its
            # text never opens a quote or a tag.
            my $end = index( $html, '-->', $lt + 4 );
            last if $end < 0;
            $pos = $end + 3;
            next;
        }
        my $gt = _tag_end( $html, $lt );
        last if $gt < 0;
        my $tag_text = substr( $html, $lt + 1, $gt - $lt - 1 );
        $pos = $gt + 1;
        next if $tag_text =~ /^!/;
        if ( $tag_text =~ m{^/\s*([a-zA-Z0-9]+)} ) {
            my $closing = lc $1;
            while ( @stack > 1 ) {
                my $done = pop @stack;
                last if $done->{tag} eq $closing;
            }
            next;
        }
        next if $tag_text !~ /^([a-zA-Z0-9]+)/;
        my $tag = lc $1;
        my $attr_text = substr( $tag_text, length $1 );
        my %attrs;
        while ( $attr_text =~ /([a-zA-Z][a-zA-Z0-9-]*)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>]+)))?/g ) {
            $attrs{ lc $1 } = defined $2 ? $2 : defined $3 ? $3 : defined $4 ? $4 : '';
        }
        my $node = {
            tag      => $tag,
            attrs    => \%attrs,
            children => [],
            text     => '',
            parent   => $stack[-1],
        };
        push @{ $stack[-1]{children} }, $node;
        push @stack, $node if !$VOID{$tag} && $tag_text !~ m{/$};
    }
    return $root;
}

sub _add_text {
    my ( $parent, $chunk ) = @_;
    return if !defined $chunk || $chunk eq '';
    push @{ $parent->{children} },
      { tag => '#text', attrs => {}, children => [], text => $chunk, parent => $parent };
    return;
}

sub _walk {
    my ($node) = @_;
    return ( $node, map { _walk($_) } @{ $node->{children} } );
}

sub _text_of {
    my ($node) = @_;
    return $node->{text} if $node->{tag} eq '#text';
    my $text = join ' ', map { _text_of($_) } @{ $node->{children} };
    $text =~ s/\s+/ /g;
    $text =~ s/^\s+|\s+$//g;
    return $text;
}

sub _direct_text_of {
    my ($node) = @_;
    my $text = join ' ',
      map { $_->{text} } grep { $_->{tag} eq '#text' } @{ $node->{children} };
    $text =~ s/\s+/ /g;
    $text =~ s/^\s+|\s+$//g;
    return $text;
}

sub _classes {
    my ($node) = @_;
    return split /\s+/, ( $node->{attrs}{class} // '' );
}

# ---------------------------------------------------------------------------
# The cascade: which declarations actually apply to an element.

sub _selector_compounds {
    my ($selector) = @_;
    return map { $_->{compound} } _selector_parts($selector);
}

sub _compound_matches {
    my ( $node, $compound ) = @_;
    return 0 if $node->{tag} eq '#root';
    # A negation is evaluated, not stripped: the compound
    # matches only where its argument does not.
    while ( $compound =~ s/:not\(([^)]*)\)// ) {
        return 0 if _compound_matches( $node, $1 );
    }
    $compound =~ s/:[a-z-]+(\([^)]*\))?//g;    # pseudo-classes: base state
    my $rest = $compound;
    # Attribute conditions are extracted first and evaluated
    # on their own terms - equality, prefix, suffix, substring,
    # word and dash-match - so the punctuation inside a quoted
    # value never reaches the class and id scans below.
    my @conditions;
    while ( $rest =~ s/\[([a-zA-Z][a-zA-Z0-9-]*)\s*(?:(\^=|\$=|\*=|~=|\|=|=)\s*(?:"([^"]*)"|'([^']*)'|([^\]"']+)))?\]// ) {
        push @conditions,
          { attr => lc $1, op => $2, want => defined $3 ? $3 : defined $4 ? $4 : $5 };
    }
    for my $cond (@conditions) {
        return 0 if !exists $node->{attrs}{ $cond->{attr} };
        next if !defined $cond->{op};
        my $have = $node->{attrs}{ $cond->{attr} } // '';
        my $want = $cond->{want} // '';
        if    ( $cond->{op} eq '=' )  { return 0 if $have ne $want }
        elsif ( $cond->{op} eq '^=' ) { return 0 if substr( $have, 0, length $want ) ne $want }
        elsif ( $cond->{op} eq '$=' ) { return 0 if substr( $have, -length $want ) ne $want }
        elsif ( $cond->{op} eq '*=' ) { return 0 if index( $have, $want ) < 0 }
        elsif ( $cond->{op} eq '~=' ) { return 0 if !grep { $_ eq $want } split /\s+/, $have }
        elsif ( $cond->{op} eq '|=' ) { return 0 if $have ne $want && substr( $have, 0, length($want) + 1 ) ne "$want-" }
    }
    if ( $rest =~ s/^([a-zA-Z][a-zA-Z0-9]*)// ) {
        return 0 if $node->{tag} ne lc $1;
    }
    my %class = map { $_ => 1 } _classes($node);
    while ( $rest =~ /\.([a-zA-Z0-9_-]+)/g ) {
        return 0 if !$class{$1};
    }
    if ( $rest =~ /#([a-zA-Z0-9_-]+)/ ) {
        return 0 if ( $node->{attrs}{id} // '' ) ne $1;
    }
    return 1;
}

# A selector as its compounds with the combinator joining
# each to the one before it: a child combinator binds the
# immediate parent, a descendant combinator any ancestor.
sub _selector_parts {
    my ($selector) = @_;
    # Compounds are split on combinators standing outside any
    # attribute brackets and quotes: a quoted value may itself
    # hold spaces and combinator characters, and those stay
    # inside their compound.
    my @parts;
    my $combinator = ' ';
    my $current    = '';
    my $depth      = 0;
    my $quote      = '';
    my $flush      = sub {
        return if $current eq '';
        push @parts, { compound => $current, combinator => $combinator };
        $current    = '';
        $combinator = ' ';
    };
    for my $ch ( split //, $selector ) {
        if ( $quote ne '' ) {
            $current .= $ch;
            $quote = '' if $ch eq $quote;
            next;
        }
        if ( $ch eq '"' || $ch eq "'" ) { $quote = $ch; $current .= $ch; next }
        if ( $ch eq '[' ) { $depth++; $current .= $ch; next }
        if ( $ch eq ']' ) { $depth--; $current .= $ch; next }
        if ( $depth == 0 && $ch eq '>' ) { $flush->(); $combinator = '>'; next }
        if ( $depth == 0 && $ch =~ /\s/ ) { $flush->(); next }
        $current .= $ch;
    }
    $flush->();
    return @parts;
}

my %MATCH_MEMO;

sub _selector_matches {
    my ( $node, $selector ) = @_;
    my @parts = _selector_parts($selector);
    return 0 if !@parts;
    # Failed ancestor matches repeat across the paths of one
    # evaluation; the memo collapses them per node and selector
    # position for the duration of this one match.
    %MATCH_MEMO = ();
    return _match_part( $node, \@parts, $#parts );
}

# Matching walks the selector right to left with
# backtracking: for a descendant step every matching ancestor
# is tried against the remaining prefix, because the closest
# one may fail a child combinator further left where a
# farther one succeeds.
sub _match_part {
    my ( $node, $parts, $i ) = @_;
    my $key = "$node|$i";
    return $MATCH_MEMO{$key} if exists $MATCH_MEMO{$key};
    my $result = _match_part_walk( $node, $parts, $i );
    $MATCH_MEMO{$key} = $result;
    return $result;
}

sub _match_part_walk {
    my ( $node, $parts, $i ) = @_;
    return 0 if !_compound_matches( $node, $parts->[$i]{compound} );
    return 1 if $i == 0;
    if ( $parts->[$i]{combinator} eq '>' ) {
        my $parent = $node->{parent};
        return 0 if !$parent || $parent->{tag} eq '#root';
        return _match_part( $parent, $parts, $i - 1 );
    }
    my $ancestor = $node->{parent};
    while ( $ancestor && $ancestor->{tag} ne '#root' ) {
        return 1 if _match_part( $ancestor, $parts, $i - 1 );
        $ancestor = $ancestor->{parent};
    }
    return 0;
}

sub _specificity {
    my ($selector) = @_;
    # Specificity counts parsed tokens: the contents of an
    # attribute condition are removed before the class and id
    # punctuation is counted, so a dot or hash inside a quoted
    # value never inflates the count.
    my ( $ids, $classes, $tags ) = ( 0, 0, 0 );
    for my $compound ( _selector_compounds($selector) ) {
        my $rest = $compound;
        $classes += () = $rest =~ /\[/g;
        $rest =~ s/\[[^\]]*\]//g;
        $ids     += () = $rest =~ /#/g;
        $classes += () = $rest =~ /\./g;
        $tags++ if $rest =~ /^[a-zA-Z]/;
    }
    return ( $ids, $classes, $tags );
}

my @RULES;
my @ALL_RULES;
my @MEDIA_RULES;
my @RENDERED_RULES;
my @RENDERED_MEDIA_RULES;

# Interactive-state pseudo-classes describe another state of the
# element, never its base style; a rule carrying one is not part
# of the base cascade.
sub _is_state_rule {
    my ($selector) = @_;
    return $selector =~ /:(?:hover|focus|focus-visible|focus-within|active|visited|link|target|checked|disabled|enabled)\b/;
}

# A cascade candidate is [importance, inline, ids, classes,
# tags, source order, value]; precedence compares in that order,
# and a full tie goes to the later declaration.
sub _tuple_beats {
    my ( $cand, $cur ) = @_;
    return 1 if !$cur;
    # Every field but the value: importance, inline, the three
    # specificity counts, rule order, declaration position.
    for my $i ( 0 .. 6 ) {
        return 1 if $cand->[$i] > $cur->[$i];
        return 0 if $cand->[$i] < $cur->[$i];
    }
    return 1;
}


# One declaration as the cascade entries it contributes: the
# border shorthands expand per edge (above), and flex-flow
# contributes its direction and wrap longhands at its own
# cascade position, so a later shorthand overrides an earlier
# longhand exactly as the browser resolves it.
sub _split_selector_list {
    my ($prelude) = @_;
    my @parts;
    my $depth = 0;
    my $quote;
    my $current = '';
    for my $ch ( split //, $prelude ) {
        if ( defined $quote ) {
            $current .= $ch;
            $quote = undef if $ch eq $quote;
            next;
        }
        if ( $ch eq '"' || $ch eq "'" ) { $quote = $ch; $current .= $ch; next; }
        if ( $ch eq '[' ) { $depth++; $current .= $ch; next; }
        if ( $ch eq ']' ) { $depth-- if $depth > 0; $current .= $ch; next; }
        if ( $ch eq ',' && $depth == 0 ) { push @parts, $current; $current = ''; next; }
        $current .= $ch;
    }
    push @parts, $current;
    return @parts;
}

sub _expand_declaration {
    my ( $prop, $value ) = @_;
    return _border_components( $prop, $value ) if $prop =~ /^border/;
    if ( $prop eq 'flex-flow' ) {
        # The two longhands are identified by token type, in
        # either order; an omitted component takes its initial,
        # which is what the shorthand resets it to.
        my ( $direction, $wrap );
        for my $token ( split /\s+/, _norm_value( $value // '' ) ) {
            next if $token eq '';
            if ( $token =~ /^(?:row|row-reverse|column|column-reverse)$/ ) { $direction = $token; }
            elsif ( $token =~ /^(?:nowrap|wrap|wrap-reverse)$/ ) { $wrap = $token; }
        }
        return (
            [ 'flex-direction', $direction // 'row' ],
            [ 'flex-wrap',      $wrap      // 'nowrap' ],
        );
    }
    if ( $prop eq 'font' ) {
        return _font_components( _norm_value( $value // '' ) );
    }
    return ();
}

sub _font_components {
    my ($value) = @_;
    # A CSS-wide keyword is a complete valid shorthand: it
    # sets every longhand to the keyword, and the value
    # machinery resolves the keyword against the ancestors.
    if ( $value =~ /^(?:inherit|initial|unset|revert|revert-layer)$/ ) {
        return (
            [ 'font-style',  $value ],
            [ 'font-weight', $value ],
            [ 'font-size',   $value ],
            [ 'line-height', $value ],
            [ 'font-family', $value ],
        );
    }
    # Tokenise keeping quoted family names whole.
    my @tokens;
    my $rest = $value;
    while ( length $rest ) {
        $rest =~ s/^\s+//;
        last if $rest eq '';
        if ( $rest =~ /^("[^"]*"|'[^']*')/ ) { push @tokens, $1; $rest = substr( $rest, length $1 ); }
        elsif ( $rest =~ /^(\S+)/ ) { push @tokens, $1; $rest = substr( $rest, length $1 ); }
        else { last; }
    }
    my $size_at;
    for my $i ( 0 .. $#tokens ) {
        if ( $tokens[$i] =~ /^(?:\d+(?:\.\d+)?(?:px|pt|pc|em|rem|ex|ch|vw|vh|%)|xx-small|x-small|small|medium|large|x-large|xx-large|smaller|larger)(?:\/|$)/ ) {
            $size_at = $i;
            last;
        }
    }
    return () if !defined $size_at;
    my ( $style, $weight ) = ( 'normal', 'normal' );
    for my $token ( @tokens[ 0 .. $size_at - 1 ] ) {
        my $t = lc $token;
        if ( $t eq 'italic' || $t eq 'oblique' ) { $style = $t; }
        elsif ( $t eq 'bold' || $t eq 'bolder' || $t eq 'lighter' || $t =~ /^[1-9]00$/ ) { $weight = $t; }
    }
    my ( $size, $line_height ) = split m{/}, $tokens[$size_at], 2;
    my $family_at = $size_at + 1;
    if ( !defined $line_height && ( $tokens[$family_at] // '' ) eq '/' ) {
        # The spaced form: 13px / 3 Menlo - the slash and the
        # line-height stand as their own tokens.
        $line_height = $tokens[ $family_at + 1 ];
        $family_at += 2;
    }
    my $family = $family_at <= $#tokens ? join ' ', @tokens[ $family_at .. $#tokens ] : '';
    # The family is required: without it the declaration is
    # invalid and the browser drops it whole, so the expansion
    # emits nothing and the standing longhands stand.
    return () if $family =~ /^\s*$/;
    return (
        [ 'font-style',  $style ],
        [ 'font-weight', $weight ],
        [ 'font-size',   $size ],
        [ 'line-height', $line_height // 'normal' ],
        [ 'font-family', $family ],
    );
}

sub _computed {
    my ( $node, $rules ) = @_;
    $rules //= \@RULES;
    my %won;
    my $order = 0;
    for my $rule (@$rules) {
        $order++;
        next if _is_state_rule( $rule->{selector} );
        next if !_selector_matches( $node, $rule->{selector} );
        my @spec = _specificity( $rule->{selector} );
        for my $prop ( keys %{ $rule->{decl} } ) {
            # Rule order and the declaration's position within
            # its rule are separate fields: packed into one
            # number, a long enough rule would outrank a later
            # rule outright.
            my $cand = [ $rule->{imp}{$prop} ? 1 : 0, 0, @spec, $order,
                $rule->{pos}{$prop} // 0, $rule->{decl}{$prop} ];
            $won{$prop} = $cand if _tuple_beats( $cand, $won{$prop} );
            # Border declarations also compete as their
            # per-edge components, with the shorthand's
            # initial values for omitted parts, so a later
            # shorthand resets an earlier side exactly as the
            # cascade orders them.
            for my $comp ( _expand_declaration( $prop, $rule->{decl}{$prop} ) ) {
                my ( $cprop, $cval ) = @$comp;
                my $ccand = [ @$cand[ 0 .. 6 ], $cval ];
                $won{$cprop} = $ccand if _tuple_beats( $ccand, $won{$cprop} );
            }
        }
    }
    if ( $node->{attrs}{style} ) {
        my ( $inline, $iimp, $ipos ) = _parse_declarations( $node->{attrs}{style} );
        for my $prop ( keys %$inline ) {
            my $cand = [ $iimp->{$prop} ? 1 : 0, 1, 0, 0, 0, 0, $ipos->{$prop} // 0,
                $inline->{$prop} ];
            $won{$prop} = $cand if _tuple_beats( $cand, $won{$prop} );
            # Inline border declarations expand into the edge
            # cascade through the same path as stylesheet ones.
            for my $comp ( _expand_declaration( $prop, $inline->{$prop} ) ) {
                my ( $cprop, $cval ) = @$comp;
                my $ccand = [ @$cand[ 0 .. 6 ], $cval ];
                $won{$cprop} = $ccand if _tuple_beats( $ccand, $won{$cprop} );
            }
        }
    }
    _resolve_shorthand_winners( \%won );
    my %style = map { $_ => $won{$_}[7] } keys %won;
    return \%style;
}

# Shorthand and longhand declarations of one property compete
# per component: a winning padding shorthand and a winning
# padding-left longhand are resolved here component by
# component on their cascade tuples, and the background colour
# is resolved between the background shorthand and
# background-color the same way.
sub _resolve_shorthand_winners {
    my ($won) = @_;
    for my $box (qw(margin padding)) {
        for my $side (qw(top right bottom left)) {
            my $long = "$box-$side";
            my @cands;
            if ( $won->{$box} ) {
                my %sides = _expand_box( $won->{$box}[7] );
                push @cands, [ @{ $won->{$box} }[ 0 .. 6 ], $sides{$side} ]
                  if defined $sides{$side};
            }
            push @cands, $won->{$long} if $won->{$long};
            next if !@cands;
            my $best = $cands[0];
            for my $cand ( @cands[ 1 .. $#cands ] ) {
                $best = $cand if _tuple_beats( $cand, $best );
            }
            $won->{$long} = $best;
        }
    }
    if ( $won->{background} && $won->{'background-color'} ) {
        my $bg_wins = _tuple_beats( $won->{background}, $won->{'background-color'} );
        my $winner  = $bg_wins ? $won->{background} : $won->{'background-color'};
        my $colour  = $bg_wins ? _colour_of( $winner->[7] ) : $winner->[7];
        if ( defined $colour ) {
            $won->{background}[7]         = $colour;
            $won->{'background-color'}[7] = $colour;
        }
    }
    return;
}

sub _colour_of {
    my ($value) = @_;
    $value = _norm_value($value);
    return $value
      if $value =~ /^(?:#[0-9a-f]{3,8}|rgba?\([^)]*\)|hsla?\([^)]*\)|[a-z]+)$/;
    return $1 if $value =~ /(#[0-9a-f]{3,8}|rgba?\([^)]*\))/;
    return undef;
}

my %INHERITED = map { $_ => 1 }
  qw(color font-family font-size font-weight line-height letter-spacing
  text-transform);

sub _resolved {
    my ( $node, $prop ) = @_;
    my $cur = $node;
    while ( $cur && $cur->{tag} ne '#root' ) {
        my $style = _computed($cur);
        if ( defined $style->{$prop} ) {
            return undef if $style->{$prop} eq 'initial';
            # currentcolor declared on the color property
            # itself is not a terminal value: it takes the
            # inherited colour, so the walk continues past it
            # (issue 421).
            return $style->{$prop}
              if $style->{$prop} !~ /^(?:inherit|unset|revert|revert-layer)$/
              && !( $prop eq 'color'
                && _norm_value( $style->{$prop} ) eq 'currentcolor' );
            # An explicit inherit takes the parent's value
            # for any property, inherited or not: the walk
            # continues past it instead of ending here.
            if ( $style->{$prop} eq 'inherit' ) {
                $cur = $cur->{parent};
                next;
            }
        }
        return undef if !$INHERITED{$prop};
        $cur = $cur->{parent};
    }
    return undef;
}

# ---------------------------------------------------------------------------
# Value normalisation and comparison. Differences are recorded as
# strings naming the region, the property, the design's value and
# the page's value.

sub _norm_value {
    my ($value) = @_;
    return undef if !defined $value;
    $value =~ s/^\s+|\s+$//g;
    $value =~ s/\s+/ /g;
    $value = lc $value;
    $value =~ s/#([0-9a-f])([0-9a-f])([0-9a-f])(?![0-9a-f])/#$1$1$2$2$3$3/g;
    $value =~ s/"/ /g;
    $value =~ s/\s+/ /g;
    $value =~ s/\s*,\s*/, /g;
    $value =~ s/^0(px|em|rem)$/0/;
    return $value;
}

sub _norm_font_family {
    my ($value) = @_;
    # _norm_value has already normalised the comma spacing; the
    # family list needs no second pass.
    return _norm_value($value);
}

# Expand a margin/padding shorthand into its four longhands.
sub _expand_box {
    my ($value) = @_;
    my @parts = split /\s+/, _norm_value($value);
    return () if !@parts;
    my ( $top, $right, $bottom, $left );
    if ( @parts == 1 ) { ( $top, $right, $bottom, $left ) = ( $parts[0] ) x 4 }
    elsif ( @parts == 2 ) { ( $top, $right, $bottom, $left ) = ( $parts[0], $parts[1], $parts[0], $parts[1] ) }
    elsif ( @parts == 3 ) { ( $top, $right, $bottom, $left ) = ( $parts[0], $parts[1], $parts[2], $parts[1] ) }
    else { ( $top, $right, $bottom, $left ) = @parts[ 0 .. 3 ] }
    return ( top => $top, right => $right, bottom => $bottom, left => $left );
}

sub _border_parts {
    my ($value) = @_;
    return () if !defined $value;
    my $v = _norm_value($value);
    return ( width => '0', style => 'none', color => undef ) if $v eq '0' || $v eq 'none';
    my %parts;
    for my $token ( split /\s+/, $v ) {
        if ( $token =~ /^(thin|medium|thick|[+-]?\d+(\.\d+)?(px|em|rem|pt)?)$/ ) { $parts{width} = $token }
        elsif ( $token =~ /^(none|solid|dashed|dotted|double|groove|ridge|inset|outset|hidden)$/ ) { $parts{style} = $token }
        else { $parts{color} = $token }
    }
    return %parts;
}

my @DIFFERENCES;

sub _difference {
    my ( $region, $property, $expected, $actual ) = @_;
    push @DIFFERENCES,
      sprintf '%s: %s - design says %s, page has %s',
      $region, $property,
      defined $expected ? "'$expected'" : 'nothing',
      defined $actual   ? "'$actual'"   : 'nothing';
}

# A value of currentcolor is compared resolved, never as the
# literal keyword (issue 421): on the color property itself it
# takes the inherited colour, and on any other property it
# takes the element's own effective colour.
sub _colour_resolved {
    my ( $node, $prop, $value ) = @_;
    return $value if !defined $value || _norm_value($value) ne 'currentcolor';
    return $node->{parent} ? _resolved( $node->{parent}, 'color' ) : undef
      if $prop eq 'color';
    return _effective( $node, 'color' );
}

# The node's effective value for a property: its own declarations
# first (including the font shorthand), then inheritance.
sub _effective {
    my ( $node, $prop ) = @_;
    my $own = _computed($node);
    if ( defined $own->{$prop} && $own->{$prop} =~ /^(?:inherit|revert|revert-layer)$/ ) {
        return _colour_resolved( $node, $prop,
            $node->{parent} ? _resolved( $node->{parent}, $prop ) : undef );
    }
    if ( defined $own->{$prop} && $own->{$prop} eq 'unset' ) {
        # unset follows the property: an inherited property
        # inherits, any other resets to its initial value.
        return _colour_resolved( $node, $prop,
            $node->{parent} ? _resolved( $node->{parent}, $prop ) : undef )
          if $INHERITED{$prop};
        return undef;
    }
    return undef if defined $own->{$prop} && $own->{$prop} eq 'initial';
    return _colour_resolved( $node, $prop, $own->{$prop} )
      if defined $own->{$prop};
    if ( $prop eq 'font-size' || $prop eq 'font-family' ) {
        if ( defined $own->{font} ) {
            my $f = _norm_value( $own->{font} );
            if ( $f =~ /(?:^|\s)(\d+(?:\.\d+)?(?:px|pt|em|rem))(?:\/\S+)?\s+(.*)$/ ) {
                return $prop eq 'font-size' ? $1 : $2;
            }
        }
    }
    if ( $prop eq 'background' && defined $own->{'background-color'} ) {
        return _colour_resolved( $node, $prop, $own->{'background-color'} );
    }
    return _colour_resolved( $node, $prop,
        _resolved( $node->{parent}, $prop ) )
      if $INHERITED{$prop} && $node->{parent};
    return undef;
}

# Check one style property of a node against the design's value.
sub _check_prop {
    my ( $region, $node, $label, $prop, $expected ) = @_;
    return if !defined $expected;
    my $key = $prop;
    $key =~ s/_/-/g;
    if ( $key eq 'border' ) {
        # A border is drawn per edge: compare the resolved
        # components of each edge against the design's parts,
        # so a longhand that removes or restyles one edge is
        # seen.
        my %want = _border_parts($expected);
        for my $side (qw(top right bottom left)) {
            _check_border_edge( $region, $node, "$label border-$side", \%want );
        }
        return;
    }
    if ( $key eq 'margin' || $key eq 'padding' ) {
        my %want = _expand_box($expected);
        my $actual_value = _effective( $node, $key );
        if ( !defined $actual_value ) {
            _difference( $region, "$label $key", $expected, undef );
            return;
        }
        my %have = _expand_box($actual_value);
        # A winning longhand overrides the shorthand's component
        # for its side; _computed has already resolved the two.
        for my $side (qw(top right bottom left)) {
            my $lv = _effective( $node, "$key-$side" );
            $have{$side} = $lv if defined $lv;
        }
        for my $side (qw(top right bottom left)) {
            next if _norm_value( $want{$side} ) eq _norm_value( $have{$side} // '' );
            _difference( $region, "$label $key-$side", $want{$side}, $have{$side} );
        }
        return;
    }
    if ( $key =~ /^(margin|padding)-(top|right|bottom|left)$/ ) {
        my ( $box, $side ) = ( $1, $2 );
        my $actual = _effective( $node, $key );
        if ( !defined $actual ) {
            my $box_value = _effective( $node, $box );
            if ( defined $box_value ) {
                my %have = _expand_box($box_value);
                $actual = $have{$side};
            }
        }
        if ( !defined $actual || _norm_value($actual) ne _norm_value($expected) ) {
            _difference( $region, "$label $key", $expected, $actual );
        }
        return;
    }
    if ( $key eq 'border' || $key =~ /^border-(top|right|bottom|left)$/ ) {
        my %want = _border_parts($expected);
        my %have = _border_parts( _effective( $node, $key ) );
        if ( !%have ) {
            my %all = _border_parts( _effective( $node, 'border' ) );
            %have = %all if %all;
        }
        for my $part (qw(width style color)) {
            next if !defined $want{$part};
            if ( !defined $have{$part} || _norm_value( $have{$part} ) ne _norm_value( $want{$part} ) ) {
                _difference( $region, "$label $key $part", $want{$part}, $have{$part} );
            }
        }
        return;
    }
    my $actual = _effective( $node, $key );
    my $equal =
      $key eq 'font-family'
      ? ( defined $actual && _norm_font_family($actual) eq _norm_font_family($expected) )
      : ( defined $actual && _norm_value($actual) eq _norm_value($expected) );
    _difference( $region, "$label $key", $expected, $actual ) if !$equal;
    return;
}

# Check a set of design properties (a spec hash) against a node.
# Keys the checker does not treat as style properties are skipped
# here and handled by the region checkers themselves.
my %NOT_STYLE = map { $_ => 1 } qw(element text items applies_to state name
  order role mock_selector mock_class identification counts field value
  placeholder rows head_state_text label position order_on_page);

sub _check_style_hash {
    my ( $region, $node, $label, $hash ) = @_;
    # The border family is judged edge by edge in one pass:
    # a side entry in the design overrides the shorthand
    # entry for its edge, exactly as the cascade resolves the
    # page's own declarations.
    if ( defined $hash->{border} || grep { /^border_(?:top|right|bottom|left)$/ } keys %$hash ) {
        my %base = defined $hash->{border} ? _border_parts( $hash->{border} ) : ();
        for my $side (qw(top right bottom left)) {
            my %want = defined $hash->{"border_$side"}
              ? _border_parts( $hash->{"border_$side"} )
              : %base;
            next if !%want;
            _check_border_edge( $region, $node, "$label border-$side", \%want );
        }
    }
    for my $key ( sort keys %$hash ) {
        next if $NOT_STYLE{$key};
        next if ref $hash->{$key};
        next if $key eq 'border' || $key =~ /^border_(?:top|right|bottom|left)$/;
        _check_prop( $region, $node, $label, $key, $hash->{$key} );
    }
    return;
}

# One edge of a border, compared on its resolved components:
# an edge whose style is none on both sides draws nothing
# either way; a drawn edge must match on style, width and
# colour.
# An edge is drawn only when its style is visible and its
# width is nonzero: a solid style at zero width draws nothing,
# exactly as a none style at any width draws nothing. A
# visible style with no width declared anywhere draws at the
# initial medium width, as the browser lays it out; and a
# width expression the checker cannot resolve (a calc() or a
# var()) is not read as zero - unresolved is not zero.
sub _edge_drawn {
    my ( $style, $width ) = @_;
    return 0 if !defined $style || $style eq 'none' || $style eq 'hidden';
    return 1 if !defined $width || $width eq '';
    return 1 if $width =~ /^(?:thin|medium|thick)$/;
    my ($n) = $width =~ /^([+-]?[0-9.]+)/;
    return 1 if !defined $n;
    return $n != 0 ? 1 : 0;
}

sub _check_border_edge {
    my ( $region, $node, $label, $want ) = @_;
    my $gs = _effective( $node, _border_edge_key( $label, 'style' ) ) // 'none';
    my $gw = _effective( $node, _border_edge_key( $label, 'width' ) );
    my $ws = $want->{style} // 'none';
    my $drawn_want = _edge_drawn( $ws, $want->{width} );
    my $drawn_got  = _edge_drawn( $gs, $gw );
    if ( $drawn_want != $drawn_got || ( $drawn_want && $gs ne $ws ) ) {
        _difference( $region, $label, _border_phrase($want), "style $gs" );
        return;
    }
    return if !$drawn_want;
    # An absent width stands at the initial medium beside a
    # visible style. An unresolved expression cannot be
    # compared as a width: where the design requires no border
    # the drawn verdict above has already counted it, and
    # where the design requires a border the unresolved width
    # is named as unresolved rather than passed over - the
    # colour comparison still runs below it.
    my $gw_cmp = defined $gw ? $gw : 'medium';
    if ( $gw_cmp =~ /^[a-z]+\(/ ) {
        _difference( $region, $label, _border_phrase($want), "width $gw_cmp (unresolved)" );
    }
    elsif ( ( $want->{width} // '' ) ne $gw_cmp ) {
        _difference( $region, $label, _border_phrase($want), "width $gw_cmp" );
        return;
    }
    my $gc = _effective( $node, _border_edge_key( $label, 'color' ) );
    # A colour that resolves to no value stands at its initial,
    # currentcolor: the element's own effective colour. It is
    # compared, never skipped.
    $gc = _effective( $node, 'color' ) if !defined $gc;
    if ( defined $want->{color} && !defined $gc ) {
        # A border colour declared on the element whose
        # resolution ends at no value - its currentcolor chain
        # reaches a colour standing at initial, on the element
        # or up the walk - is named unresolved, the same
        # treatment as an unresolved width above, rather than
        # passed over in silence.
        my $own = _computed($node);
        my $declared = $own->{ _border_edge_key( $label, 'color' ) };
        if ( defined $declared ) {
            _difference( $region, $label, _border_phrase($want),
                "color $declared (unresolved)" );
            return;
        }
    }
    if ( defined $want->{color} && defined $gc
        && _norm_value( $want->{color} ) ne _norm_value($gc) ) {
        _difference( $region, $label, _border_phrase($want), "color $gc" );
        return;
    }
    return;
}

sub _border_edge_key {
    my ( $label, $kind ) = @_;
    my ($side) = $label =~ /border-(top|right|bottom|left)$/;
    return "border-$side-$kind";
}

sub _border_phrase {
    my ($want) = @_;
    return join ' ', grep { defined } ( $want->{width}, $want->{style}, $want->{color} );
}

sub _check_text {
    my ( $region, $label, $node, $expected ) = @_;
    return if !defined $expected;
    if ( !$node ) {
        _difference( $region, "$label text", $expected, undef );
        return;
    }
    my $actual = _text_of($node);
    _difference( $region, "$label text", $expected, $actual )
      if $actual ne $expected;
    return;
}

# ---------------------------------------------------------------------------
# Region identification, by role.

sub _contains {
    my ( $ancestor, $node ) = @_;
    my $cur = $node;
    while ($cur) {
        return 1 if $cur == $ancestor;
        $cur = $cur->{parent};
    }
    return 0;
}

sub _doc_order {
    my ($root) = @_;
    my @nodes = _walk($root);
    my %position;
    $position{ $nodes[$_] } = $_ for 0 .. $#nodes;
    return \%position;
}

sub _first_descendant {
    my ( $node, $predicate ) = @_;
    for my $candidate ( _walk($node) ) {
        next if $candidate == $node;
        return $candidate if $predicate->($candidate);
    }
    return undef;
}

my @SECTION_NAMES = qw(TITLE ICON HEAD BOOKMARK NOTE STASH HTML CODE1);

sub _identify_regions {
    my ( $root, $body_node ) = @_;
    my $position = _doc_order($root);
    my @nodes    = _walk($root);
    my %region;

    # The layout: the grid container with three column tracks.
    for my $node (@nodes) {
        my $style = _computed($node);
        next if ( $style->{display} // '' ) ne 'grid';
        my $columns = $style->{'grid-template-columns'} // '';
        my @tracks = $columns =~ /minmax\([^)]*\)|\S+/g;
        if ( @tracks == 3 ) {
            $region{layout} = $node;
            last;
        }
    }

    # The top bar: the region before the layout carrying the
    # product name in a strong element.
    my ($strong) = grep {
        $_->{tag} eq 'strong' && _direct_text_of($_) eq 'Developer Dashboard'
    } @nodes;
    if ( $strong && $region{layout} ) {
        my $cur = $strong;
        while ( $cur->{parent} && $cur->{parent}{tag} ne '#root' ) {
            my $parent = $cur->{parent};
            last if _contains( $parent, $region{layout} );
            $cur = $parent;
            $region{top_bar} = $cur;
        }
    }

    if ( $region{layout} ) {
        my @columns = grep { $_->{tag} ne '#text' } @{ $region{layout}{children} };
        for my $child (@columns) {
            my @names_in_order;
            for my $node ( _walk($child) ) {
                my $text = _direct_text_of($node);
                push @names_in_order, $text
                  if grep { $_ eq $text } @SECTION_NAMES;
            }
            my $hits = 0;
            my $next = 0;
            for my $name (@names_in_order) {
                if ( $name eq $SECTION_NAMES[$next] ) { $hits++; $next++ }
            }
            $region{left_rail} = $child if $hits >= 6 && !$region{left_rail};
            $region{centre_column} = $child
              if _first_descendant( $child, sub { $_[0]{tag} eq 'h1' } )
              && !$region{centre_column};
        }
        for my $child (@columns) {
            next if $region{left_rail} && $child == $region{left_rail};
            next if $region{centre_column} && $child == $region{centre_column};
            $region{right_guidance_panel} = $child;
        }
    }

    if ( !$region{centre_column} ) {
        # The centre also stands where the block container
        # stands: a document whose grid the role finder could
        # not read (a restyled track list, in the rendered
        # document) still carries its editor form, and the
        # cards are identified from it rather than reported
        # missing against a layout the finder never claimed.
        my ($blocks) = grep { ( $_->{attrs}{id} // '' ) eq 'instruction-blocks' } @nodes;
        if ($blocks) {
            my $cur = $blocks;
            while ( $cur->{parent} && $cur->{parent}{tag} ne '#root' ) {
                $cur = $cur->{parent};
                if ( $cur->{tag} eq 'form' ) { $region{centre_column} = $cur; last }
            }
        }
    }

    # The note strip: a region after the layout carrying the
    # design note's heading.
    if ( $region{layout} ) {
        for my $node (@nodes) {
            next if _contains( $region{layout}, $node );
            next
              if $position->{$node} < $position->{ $region{layout} };
            my $heading = _first_descendant(
                $node,
                sub {
                    ( $_[0]{tag} eq 'h2' || $_[0]{tag} eq 'h3' )
                      && _text_of( $_[0] ) =~ /^Note - Proposal 1/;
                }
            );
            if ($heading) {
                $region{note_strip} = $node
                  if !$region{note_strip}
                  || _contains( $region{note_strip}, $node );
            }
        }
    }
    $region{body}     = $body_node;
    $region{position} = $position;
    return \%region;
}

# ---------------------------------------------------------------------------
# The region checkers. Each appends to @DIFFERENCES.

# Whether a media condition list applies at a viewport width.
# The list is a chain of enclosing condition sets (nested media
# blocks): every link must apply. Each link is a set of
# comma-separated alternatives: the link applies when any one
# alternative applies on this screen read - a print alternative
# never does, and an alternative's width conditions must all
# hold at the width.
sub _media_applies_at {
    my ( $media, $width ) = @_;
    return 1 if !defined $media;
    for my $link ( split /\n\@\@\n/, $media ) {
        my $link_applies = 0;
        for my $alt ( split /,/, $link ) {
            next if $alt =~ /\bprint\b/;
            my $ok = 1;
            my $rest = $alt;
            while ( $rest =~ /max-width:\s*([0-9.]+)px/g ) { $ok = 0 if $width > $1 }
            $rest = $alt;
            while ( $rest =~ /min-width:\s*([0-9.]+)px/g ) { $ok = 0 if $width < $1 }
            if ($ok) { $link_applies = 1; last }
        }
        return 0 if !$link_applies;
    }
    return 1;
}

# The rules standing at a viewport width, in source order: the
# base rules and the media rules that apply there.
sub _rules_at_width {
    my ($width) = @_;
    return grep { _media_applies_at( $_->{media}, $width ) } @ALL_RULES;
}

sub _check_layout {
    my ( $region, $rspec ) = @_;
    my $layout = $region->{layout};
    if ( !$layout ) {
        _difference( 'layout', 'the three-column layout', 'a grid of 240px, 1fr, 270px', undef );
        return;
    }
    my $style = _computed($layout);
    _check_prop( 'layout', $layout, 'layout', 'display', 'grid' );
    my $columns = $style->{'grid-template-columns'} // '';
    my @tracks = map { my $t = $_; $t =~ s/^minmax\(\s*0\s*,\s*(.*?)\s*\)$/$1/; _norm_value($t) }
      ( $columns =~ /minmax\([^)]*\)|\S+/g );
    my @want = map { _norm_value($_) } @{ $rspec->{left_rail}{placement}{parent}{grid_template_columns} };
    _difference( 'layout', 'grid-template-columns', join( ', ', @want ), join( ', ', @tracks ) )
      if join( ',', @tracks ) ne join( ',', @want );
    _check_prop( 'layout', $layout, 'layout', 'min_height',
        $rspec->{left_rail}{placement}{parent}{min_height} );

    # The responsive rule: at 900px or less the layout becomes a
    # single column and the regions stack. Two forms carry the
    # ruled stack: the grid form (one 1fr track) and, since issue
    # 377 stacked the editing column first at phone width, the
    # flex form (a flex column). The judgement resolves the full
    # cascade at every width in that range where the applicable
    # rules can change - 900px itself and every breakpoint
    # boundary at or below it - so a narrower override restoring
    # the desktop columns is judged where it applies.
    my %width_seen;
    my @widths = grep { !$width_seen{$_}++ } (
        900,
        map  { $_->{media} =~ /max-width:\s*([0-9.]+)px/g, $_->{media} =~ /min-width:\s*([0-9.]+)px/g }
        grep { defined $_->{media} } @MEDIA_RULES
    );
    # The cascade is constant between boundaries, so one
    # interior point per interval stands for the whole
    # interval; the boundaries alone would let a lapsed rule
    # hide in the gap.
    my @bounds = sort { $b <=> $a } grep { $_ <= 900 } @widths;
    my @interior;
    for my $i ( 0 .. $#bounds - 1 ) {
        my ( $a, $b ) = @bounds[ $i, $i + 1 ];
        push @interior, int( ( $a + $b ) / 2 ) if $a - $b > 1;
    }
    push @interior, int( $bounds[-1] / 2 ) if @bounds && $bounds[-1] > 1;
    push @widths, @interior;
    for my $width ( sort { $b <=> $a } grep { $_ <= 900 } @widths ) {
        my @media = _rules_at_width($width);
        my $media_style = _computed( $layout, \@media );
        my $display = $media_style->{display} // '';
        my $is_grid = $display eq 'grid';
        my $stacked =
          _norm_value( $media_style->{'grid-template-columns'} // '' ) =~ /^(minmax\(0, )?1fr\)?$/;
        my $flex_direction =
          _norm_value( $media_style->{'flex-direction'} // 'row' );
        # The wrap is judged at its effective value: flex-wrap
        # is not inherited, so a CSS-wide keyword on it (initial,
        # or unset acting as initial) stands at nowrap, which
        # _effective reports as no value.
        my $flex_wrap = do {
            my @saved = @RULES;
            @RULES = @media;
            my $w = _effective( $layout, 'flex-wrap' );
            @RULES = @saved;
            _norm_value( $w // 'nowrap' );
        };
        my $is_flex_display = $display =~ /^(?:flex|inline-flex)$/;
        my $is_flex_column =
          $is_flex_display
          && ( $flex_direction eq 'column' || $flex_direction eq 'column-reverse' )
          && $flex_wrap eq 'nowrap';
        _difference( 'layout', "responsive rule at ${width}px",
            'the regions stack in a single column',
            $is_grid ? 'the grid keeps more than one track there'
            : ( $is_flex_display
                && ( $flex_direction eq 'column' || $flex_direction eq 'column-reverse' ) )
            ? 'the flex workspace wraps there (flex-wrap: '
              . $flex_wrap
              . '), so the regions do not stay in one column'
            : $is_flex_display
            ? 'the flex workspace does not stack (flex-direction: '
              . $flex_direction . ')'
            : 'the workspace is neither a one-track grid nor a flex column there (display: '
              . ( $display eq '' ? 'unset' : $display ) . ')' )
          if !( $is_grid && $stacked ) && !$is_flex_column;
        for my $name (qw(left_rail centre_column right_guidance_panel)) {
            my $node = $region->{$name} or next;
            my $region_media = _computed( $node, \@media );
            if ( ( $region_media->{display} // '' ) eq 'none' ) {
                _difference( $name, "responsive rule at ${width}px",
                    'the region stacks in the single column',
                    'the region is hidden (display: none)' );
            }
            my $position = _norm_value( $region_media->{position} // 'static' );
            if ( $position eq 'absolute' || $position eq 'fixed' ) {
                _difference( $name, "responsive rule at ${width}px",
                    'the region stacks in the single column',
                    "the region is out of flow there (position: $position)" );
            }
        }
        _check_responsive_placement( $layout, $width, \@media )
          if $is_grid;
    }
    return;
}

sub _check_responsive_placement {
    my ( $layout, $width, $rules ) = @_;
    my @saved = @RULES;
    @RULES = @$rules;
    for my $item ( _grid_items($layout) ) {
        next if ref $item ne 'HASH';
        my $computed = _computed($item);
        my $display  = $computed->{display};
        next if defined $display && $display eq 'none';
        my $position = $computed->{position};
        next if defined $position && $position =~ /^(?:absolute|fixed)$/;
        my $column = $computed->{'grid-column'};
        next if !defined $column;
        my ($start) = split m{/}, $column;
        $start =~ s/^\s+|\s+$//g;
        next if $start !~ /^\d+$/ || $start < 2;
        my $name = $item->{tag};
        $name .= '#' . $item->{attrs}{id} if $item->{attrs}{id};
        _difference( 'layout', "responsive placement at ${width}px",
            'every item in the single track', "$name in column $start" );
    }
    @RULES = @saved;
}

sub _check_top_bar {
    my ( $region, $rspec ) = @_;
    my $bar  = $region->{top_bar};
    my $spec = $rspec->{top_bar};
    if ( !$bar ) {
        _difference( 'top_bar', 'the top bar', 'the page header bar', undef );
        return;
    }
    _check_style_hash( 'top_bar', $bar, 'top bar', $spec->{placement} );
    _check_style_hash( 'top_bar', $bar, 'top bar', $spec->{box} );
    my @elements = @{ $spec->{elements} };
    my ($strong) = grep { $_->{tag} eq 'strong' } _walk($bar);
    _check_text( 'top_bar', 'product name', $strong, $elements[0]{text} );
    _check_prop( 'top_bar', $strong, 'product name', 'font_size', $elements[0]{font_size} )
      if $strong;
    my ($span) = grep { $_->{tag} eq 'span' } _walk($bar);
    _check_text( 'top_bar', 'page state', $span, $elements[1]{text} );
    if ($span) {
        _check_prop( 'top_bar', $span, 'page state', 'font_size', $elements[1]{font_size} );
        _check_prop( 'top_bar', $span, 'page state', 'color',     $elements[1]{color} );
    }
    my @buttons = grep { $_->{tag} eq 'button' } _walk($bar);
    if ( @buttons != $spec->{counts}{buttons} ) {
        _difference( 'top_bar', 'buttons',
            $spec->{counts}{buttons} . ' (' . join( ', ', @{ $spec->{counts}{button_texts_in_order} } ) . ')',
            scalar(@buttons) . ( @buttons ? ' (' . join( ', ', map { _text_of($_) } @buttons ) . ')' : '' ) );
    }
    # The buttons' order is its own comparison: the page's
    # sequence, with the accounted Play control set aside,
    # against the design's order - so two conforming buttons
    # standing swapped are named even when the count conforms.
    my @page_order = map { _text_of($_) } @buttons;
    my @accounted  = grep { $_ ne 'Play' } @page_order;
    my @design_order = @{ $spec->{counts}{button_texts_in_order} };
    _difference( 'top_bar', 'button order',
        join( ', ', @design_order ), join( ', ', @accounted ) )
      if join( ',', @accounted ) ne join( ',', @design_order );
    # The specified buttons are checked whether or not the
    # count differs: each is found by its text, so an extra
    # control standing in the bar does not mask them.
    for my $i ( 0 .. $#{ $spec->{counts}{button_texts_in_order} } ) {
        my $want  = $elements[ 2 + $i ];
        my $label = "button " . ( $i + 1 );
        my ($button) = grep { _text_of($_) eq $want->{text} } @buttons;
        if ( !$button ) {
            _difference( 'top_bar', $label, "the $want->{text} button", undef );
            next;
        }
        _check_style_hash( 'top_bar', $button, $label, $spec->{button_style} );
        _check_prop( 'top_bar', $button, $label, 'background', $want->{background} );
    }
    return;
}

sub _check_left_rail {
    my ( $region, $rspec ) = @_;
    my $rail = $region->{left_rail};
    my $spec = $rspec->{left_rail};
    if ( !$rail ) {
        _difference( 'left_rail', 'the left rail', 'the section navigation rail', undef );
        return;
    }
    _check_style_hash( 'left_rail', $rail, 'rail', $spec->{box} );

    my ($heading) = grep { $_->{tag} eq 'h2' } _walk($rail);
    _check_text( 'left_rail', 'rail heading', $heading, $spec->{heading}{text} );
    _check_style_hash( 'left_rail', $heading, 'rail heading', $spec->{heading} ) if $heading;

    my ($intro) = grep { $_->{tag} eq 'p' } _walk($rail);
    if ( !$intro ) {
        _difference( 'left_rail', 'intro paragraph', $spec->{intro_paragraph}{text}, undef );
    }
    else {
        _check_text( 'left_rail', 'intro paragraph', $intro, $spec->{intro_paragraph}{text} );
        _check_style_hash( 'left_rail', $intro, 'intro paragraph', $spec->{intro_paragraph} );
    }

    my @entries = grep { $_->{tag} eq 'a' } _walk($rail);
    if ( @entries != @{ $spec->{entries} } ) {
        _difference( 'left_rail', 'section entries',
            scalar( @{ $spec->{entries} } ) . ' in emit order', scalar(@entries) );
    }
    for my $i ( 0 .. $#{ $spec->{entries} } ) {
        my $want  = $spec->{entries}[$i];
        my $entry = $entries[$i];
        my $label = "entry " . ( $i + 1 ) . " ($want->{name})";
        if ( !$entry ) {
            _difference( 'left_rail', $label, 'present in the rail', undef );
            next;
        }
        my @parts = grep { $_ != $entry } _walk($entry);
        my ($name_el) = grep { _direct_text_of($_) eq $want->{name} } @parts;
        if ( !$name_el ) {
            _difference( 'left_rail', "$label name", $want->{name}, _text_of($entry) );
            next;
        }
        my ($tag_el) = grep {
            $_ != $name_el && _direct_text_of($_) ne ''
              && _direct_text_of($_) !~ /^\s*$/
              && length( _direct_text_of($_) ) <= 20
              && _direct_text_of($_) ne $want->{name}
        } @parts;
        my ($desc_el) = grep {
            $_ != $name_el && ( !$tag_el || $_ != $tag_el )
              && _direct_text_of($_) ne ''
        } @parts;
        $desc_el = ( sort { length( _direct_text_of($b) ) <=> length( _direct_text_of($a) ) }
            grep { $_ != $name_el && ( !$tag_el || $_ != $tag_el ) && _direct_text_of($_) ne '' } @parts )[0]
          if $desc_el;
        _check_prop( 'left_rail', $entry, $label, 'padding',       $spec->{entry_style}{padding} );
        _check_prop( 'left_rail', $entry, $label, 'border_radius', $spec->{entry_style}{border_radius} );
        _check_prop( 'left_rail', $entry, $label, 'margin_bottom', $spec->{entry_style}{margin_bottom} );
        _check_prop( 'left_rail', $entry, $label, 'display',         $spec->{entry_style}{display} );
        _check_prop( 'left_rail', $entry, $label, 'text_decoration', $spec->{entry_style}{text_decoration} );
        _check_prop( 'left_rail', $name_el, "$label name", 'font_family', $spec->{entry_style}{font_family} );
        _check_prop( 'left_rail', $name_el, "$label name", 'font_size',   $spec->{entry_style}{font_size} );
        _check_prop( 'left_rail', $name_el, "$label name", 'color',       $spec->{entry_style}{color} )
          if $want->{state} ne 'active';
        if ($tag_el) {
            _check_text( 'left_rail', "$label tag", $tag_el, $want->{tag} );
            my %tag_style = %{ $spec->{entry_tag_style} };
            if ( $want->{state} eq 'hidden-section' ) {
                # The hidden-section style overrides the standard
                # tag colours; it is checked on its own below.
                delete @tag_style{qw(background color)};
            }
            _check_style_hash( 'left_rail', $tag_el, "$label tag", \%tag_style );
        }
        else {
            _difference( 'left_rail', "$label tag", $want->{tag}, undef );
        }
        if ($desc_el) {
            _check_text( 'left_rail', "$label description", $desc_el, $want->{description} );
            my %desc_style = %{ $spec->{entry_description_style} };
            delete $desc_style{color} if $want->{state} eq 'active';
            _check_style_hash( 'left_rail', $desc_el, "$label description", \%desc_style );
        }
        else {
            _difference( 'left_rail', "$label description", $want->{description}, undef );
        }
        if ( $want->{state} eq 'active' ) {
            _check_prop( 'left_rail', $entry, "$label (active)", 'background', $spec->{active_entry_style}{background} );
            _check_prop( 'left_rail', $entry, "$label (active)", 'color',      $spec->{active_entry_style}{color} );
            _check_prop( 'left_rail', $desc_el, "$label (active) description", 'color',
                $spec->{active_entry_style}{description_color} )
              if $desc_el;
        }
        if ( $want->{state} eq 'hidden-section' && $tag_el ) {
            _check_prop( 'left_rail', $tag_el, "$label tag", 'background', $spec->{hidden_section_entry}{tag_background} );
            _check_prop( 'left_rail', $tag_el, "$label tag", 'color',      $spec->{hidden_section_entry}{tag_color} );
        }
    }
    my @buttons = grep { $_->{tag} eq 'button' } _walk($rail);
    for my $button (@buttons) {
        _difference( 'left_rail', 'rail contents',
            'the heading, the intro paragraph and the eight entries only',
            'an extra button ("' . _text_of($button) . '") inside the rail' );
    }
    # The rail's direct contents are the heading, the intro
    # paragraph and the entries; any other direct element is
    # extra content the design does not carry.
    my %want_children = ( h2 => 1, p => 1, a => scalar( @{ $spec->{entries} } ) );
    my %seen_children;
    for my $child ( @{ $rail->{children} } ) {
        next if $child->{tag} eq '#text';
        $seen_children{ $child->{tag} }++;
        next if $seen_children{ $child->{tag} } <= ( $want_children{ $child->{tag} } // 0 );
        _difference( 'left_rail', 'rail contents',
            'the heading, the intro paragraph and the eight entries only',
            'an extra ' . $child->{tag} . ' element ("' . _text_of($child) . '") inside the rail' );
    }
    return;
}

# A block's card is the outermost element whose subtree names
# exactly that one block: the addables container names three,
# the name element names one but stands inside the card.
sub _block_cards {
    my ($centre) = @_;
    my @cards = grep { $_->{tag} eq 'div' || $_->{tag} eq 'section' } _walk($centre);
    my %card_for;
    for my $candidate (@cards) {
        my %names;
        for my $node ( _walk($candidate) ) {
            my $text = _direct_text_of($node);
            $names{$text} = 1 if $text =~ /^(TITLE|HEAD|STASH|HTML|CODE1)$/;
        }
        next if keys %names != 1;
        my ($name) = keys %names;
        $card_for{$name} = $candidate
          if !$card_for{$name} || _contains( $candidate, $card_for{$name} );
    }
    return %card_for;
}

# A font stack judged by the families it carries (Ryan's
# ruling on the monospace stack): the judgement fails only
# when a family the design names is absent from the page's
# stack, so the product's Menlo-first stack, which carries the
# design's Consolas, conforms.
sub _check_family_membership {
    my ( $region, $node, $label, $expected ) = @_;
    return if !$node || !defined $expected;
    my $actual = _effective( $node, 'font-family' );
    if ( !defined $actual ) {
        _difference( $region, "$label font-family", $expected, undef );
        return;
    }
    my %carried = map { $_ => 1 }
      map { my $f = lc $_; $f =~ s/^\s+|\s+$//g; $f =~ s/^["']|["']$//g; $f }
      split /,/, $actual;
    my @missing =
      grep { !$carried{$_} }
      map { my $f = lc $_; $f =~ s/^\s+|\s+$//g; $f =~ s/^["']|["']$//g; $f }
      split /,/, $expected;
    _difference( $region, "$label font-family", $expected, $actual ) if @missing;
    return;
}

# A line height judged by measurement (Ryan's ruling): the
# computed value as a ratio to the element's own computed font
# size, against the design's ratio, under a tolerance of 0.1.
# A line height the page nowhere declares is not measurable
# from the document and is not judged, either way.
sub _check_line_height {
    my ( $region, $node, $label, $expected ) = @_;
    return if !$node || !defined $expected;
    my $lh = _effective( $node, 'line-height' );
    return if !defined $lh || $lh eq 'normal';
    my $ratio;
    if ( $lh =~ /^([\d.]+)px$/ ) {
        my $lh_px = $1;
        my $fs    = _effective( $node, 'font-size' );
        return if !defined $fs || $fs !~ /^([\d.]+)px$/ || $1 == 0;
        $ratio = $lh_px / $1;
    }
    elsif ( $lh =~ /^[\d.]+$/ ) { $ratio = $lh + 0 }
    else                        { return }
    return if abs( $ratio - $expected ) <= 0.1;
    _difference( $region, "$label line-height",
        "$expected", sprintf( '%.2f', $ratio ) );
    return;
}

# The card's separation (Ryan's ruling): the design's
# margin_bottom is judged on the margin that provides the
# effective separation - the card's own where it declares one,
# otherwise the inner stack's. Where neither declares one the
# entry is not counted.
# The per-edge components a border-family declaration
# contributes to the cascade: the border shorthand sets all
# four edges, a side shorthand one edge, the axis shorthands
# expand by the box pattern; omitted shorthand parts take
# their initial values (width medium, style none), so a
# reset competes on equal footing with what it resets.
sub _border_components {
    my ( $prop, $value ) = @_;
    my @out;
    if ( $prop eq 'border' || $prop =~ /^border-(?:top|right|bottom|left)$/ ) {
        my %parts = _border_parts($value);
        # The value "none" is a style only: the parts reader's
        # zero width for it is a comparison convenience, and
        # the shorthand leaves the width at its initial value.
        delete $parts{width} if _norm_value($value) eq 'none';
        $parts{width} //= 'medium';
        $parts{style} //= 'none';
        $parts{color} //= 'currentcolor';
        my @sides = $prop eq 'border' ? qw(top right bottom left) : ( substr( $prop, 7 ) );
        for my $side (@sides) {
            push @out, [ "border-$side-width", $parts{width} ],
              [ "border-$side-style", $parts{style} ],
              [ "border-$side-color", $parts{color} ];
        }
    }
    elsif ( $prop =~ /^border-(width|style|color)$/ ) {
        my $kind  = $1;
        my %sides = _expand_box($value);
        for my $side ( keys %sides ) {
            push @out, [ "border-$side-$kind", $sides{$side} ];
        }
    }
    return @out;
}

# A border shows on an edge when that edge's cascaded style
# is a drawn one and its width is not zero; a colour alone
# draws nothing, because the style stands at its initial
# none. Returns a description of the first visible edge, or
# undef.
sub _visible_border_edge {
    my ($node) = @_;
    for my $side (qw(top right bottom left)) {
        my $style = _effective( $node, "border-$side-style" );
        my $width = _effective( $node, "border-$side-width" );
        next if !_edge_drawn( $style, $width );
        return "border-$side: " . ( defined $width ? "$width " : '' ) . $style;
    }
    return undef;
}

sub _check_card_separation {
    my ( $card, $label, $expected ) = @_;
    my $actual = _effective( $card, 'margin-bottom' );
    if ( !defined $actual ) {
        my ($stack) =
          grep { ( $_->{attrs}{class} // '' ) =~ /\beditor-stack\b/ } _walk($card);
        $actual = _effective( $stack, 'margin-bottom' ) if $stack;
    }
    return if !defined $actual;
    _difference( 'centre_column', "$label card margin-bottom", $expected, $actual )
      if _norm_value($actual) ne _norm_value($expected);
    return;
}

# A present block's card is judged in full: its own style and
# the separation that stands for its margin_bottom, its head
# (the state text and the head style, the state span's colour,
# and the name span's font judged by the families it carries),
# and its field - the element kind, the field value the
# specification names (the input's live value, serialised into
# the rendered document by the driver), and the field style.
# The TITLE field is the element the reader sees and takes its
# style exception; the STASH field is an overlay editor, so
# its field is judged on its visible surface - the overlay's
# style, its measured line height, and, at the empty state,
# whether the design's placeholder text stands on that
# surface. The rows entry describes the mock's empty-field
# box; the built editor's height follows its content, so rows
# is not encoded as a number.
sub _check_present_block {
    my ( $found, $block, $spec ) = @_;
    my $label = "block $block->{name} (present)";
    my %card_style = %{ $spec->{block_style} };
    my $margin_bottom = delete $card_style{margin_bottom};
    _check_style_hash( 'centre_column', $found, "$label card", \%card_style );
    _check_card_separation( $found, $label, $margin_bottom )
      if defined $margin_bottom;
    my ($head_el) = grep { ( $_->{attrs}{class} // '' ) =~ /\beditor-block-label\b/ }
      _walk($found);
    if ( !$head_el ) {
        _difference( 'centre_column', "$label head", 'a block head', undef );
    }
    else {
        my ($name_el) =
          grep { ( $_->{attrs}{class} // '' ) =~ /\beditor-block-name\b/ } _walk($head_el);
        my ($state_el) =
          grep { ( $_->{attrs}{class} // '' ) =~ /\beditor-block-state\b/ } _walk($head_el);
        _check_text( 'centre_column', "$label head state", $state_el, $block->{head_state_text} );
        my %head_style = %{ $spec->{block_head_style} };
        delete @head_style{qw(name_font_family state_color)};
        _check_style_hash( 'centre_column', $head_el, "$label head", \%head_style );
        _check_family_membership( 'centre_column', $name_el, "$label head name",
            $spec->{block_head_style}{name_font_family} );
        _check_prop( 'centre_column', $state_el, "$label head state", 'color',
            $spec->{block_head_style}{state_color} )
          if $state_el;
    }
    my ($field_el) = grep { $_->{tag} eq 'input' || $_->{tag} eq 'textarea' } _walk($found);
    if ( !$field_el ) {
        _difference( 'centre_column', "$label field", "a $block->{field}{element} field", undef );
        return;
    }
    if ( $field_el->{tag} ne $block->{field}{element} ) {
        _difference( 'centre_column', "$label field",
            "a $block->{field}{element} field", "a $field_el->{tag} field" );
        return;
    }
    if ( defined $block->{field}{value} ) {
        my $actual = $field_el->{attrs}{value};
        _difference( 'centre_column', "$label field value", $block->{field}{value}, $actual )
          if !defined $actual || $actual ne $block->{field}{value};
    }
    if ( $block->{name} eq 'TITLE' ) {
        my $field_display = _computed($field_el)->{display};
        _difference( 'centre_column', "$label field",
            'a field surface that generates a box', "display: $field_display - no box" )
          if defined $field_display && $field_display =~ /^(?:none|contents)$/;
        my %field_style = %{ $spec->{block_field_style} };
        $field_style{$_} = $spec->{title_field_style_exception}{$_}
          for keys %{ $spec->{title_field_style_exception} // {} };
        my $line_height = delete $field_style{line_height};
        _check_style_hash( 'centre_column', $field_el, "$label field", \%field_style );
        _check_line_height( 'centre_column', $field_el, "$label field", $line_height );
    }
    else {
        # The overlay editor: the visible surface is the
        # overlay element; the textarea is its input layer.
        my ($overlay) = grep {
            my %classes = map { $_ => 1 } split /\s+/, $_->{attrs}{class} // '';
            $classes{'editor-overlay'}
        } _walk($found);
        if ( !$overlay ) {
            _difference( 'centre_column', "$label field", 'a visible field surface', undef );
            return;
        }
        my $overlay_display = _computed($overlay)->{display};
        _difference( 'centre_column', "$label field",
            'a field surface that generates a box', "display: $overlay_display - no box" )
          if defined $overlay_display && $overlay_display =~ /^(?:none|contents)$/;
        my %field_style = %{ $spec->{block_field_style} };
        my $line_height = delete $field_style{line_height};
        my $font        = delete $field_style{font_family};
        # The design's border 0 is the absence of a border; the
        # overlay declares none and shows none (the card carries
        # the border), so the entry is satisfied by absence. A
        # declared border that would show is a departure and is
        # named.
        delete $field_style{border};
        my $visible_edge = _visible_border_edge($overlay);
        _difference( 'centre_column', "$label field border",
            $spec->{block_field_style}{border}, $visible_edge )
          if defined $visible_edge;
        _check_style_hash( 'centre_column', $overlay, "$label field", \%field_style );
        _check_family_membership( 'centre_column', $overlay, "$label field", $font );
        _check_line_height( 'centre_column', $overlay, "$label field", $line_height );
        if ( defined $block->{field}{placeholder} ) {
            my $content = _text_of($field_el);
            if ( $content =~ /^\s*[A-Z][A-Z0-9]*:\s*$/ ) {
                _difference( 'centre_column', "$label field empty state",
                    'the placeholder text "' . $block->{field}{placeholder} . '" on the field',
                    'no placeholder text on the field' )
                  if index( _text_of($overlay), $block->{field}{placeholder} ) < 0;
            }
            else {
                # The design's fresh body is empty: a value
                # beyond the bare directive is a departure in
                # its own right, whatever the head and overlay
                # still present.
                _difference( 'centre_column', "$label field value",
                    'an empty body beyond the directive line',
                    'the value "' . $content . '"' );
            }
        }
    }
    return;
}

sub _check_centre_column {
    my ( $region, $rspec, $rendered_centre, $render_staged ) = @_;
    my $centre = $region->{centre_column};
    my $spec   = $rspec->{centre_column};
    if ( !$centre ) {
        _difference( 'centre_column', 'the centre column', 'the page blocks column', undef );
        return;
    }
    _check_style_hash( 'centre_column', $centre, 'centre column', $spec->{box} );

    my ($h1) = grep { $_->{tag} eq 'h1' } _walk($centre);
    my $card = $h1 ? $h1->{parent} : undef;
    if ( !$card ) {
        _difference( 'centre_column', 'introduction card', 'the introduction card', undef );
    }
    else {
        _check_style_hash( 'centre_column', $card, 'introduction card', $spec->{introduction_card}{box} );
        _check_text( 'centre_column', 'introduction heading', $h1, $spec->{introduction_card}{heading}{text} );
        _check_style_hash( 'centre_column', $h1, 'introduction heading', $spec->{introduction_card}{heading} );
        my ($p) = grep { $_->{tag} eq 'p' } _walk($card);
        _check_text( 'centre_column', 'introduction paragraph', $p, $spec->{introduction_card}{paragraph}{text} );
        _check_style_hash( 'centre_column', $p, 'introduction paragraph', $spec->{introduction_card}{paragraph} )
          if $p;
    }

    # The blocks. A missing block is carried by an addable card;
    # a present block is carried by a block card with a head and a
    # field. The missing blocks are judged on the served page as
    # it stands; the present blocks are built by the page's own
    # script, so a present block with no card in the served
    # document is looked for in the rendered centre column, the
    # page the reader receives, when the script-executing read
    # is staged.
    my %card_for = _block_cards($centre);
    if ($render_staged) {
        # Present blocks are judged on the rendered page alone:
        # a card the page the reader receives does not carry
        # does not stand, whatever the served document holds -
        # including when the rendered centre was never
        # identified, where the rendered map is empty and no
        # served card answers in its place. The served map
        # keeps the missing blocks.
        my %rendered_for = $rendered_centre ? _block_cards($rendered_centre) : ();
        for my $block ( @{ $spec->{blocks} } ) {
            next if $block->{state} ne 'present';
            if ( $rendered_for{ $block->{name} } ) {
                $card_for{ $block->{name} } = $rendered_for{ $block->{name} };
            }
            else {
                delete $card_for{ $block->{name} };
            }
        }
    }
    for my $block ( @{ $spec->{blocks} } ) {
        my $label = "block $block->{name} ($block->{state})";
        my $found = $card_for{ $block->{name} };
        if ( !$found ) {
            # A present block is judged on the rendered page; with
            # no rendered read staged it is not evaluated here at
            # all - the gate names the staging failure itself, and
            # the served document is never made to answer for a
            # card the page script builds.
            next if $block->{state} eq 'present' && !$render_staged;
            _difference( 'centre_column', $label,
                $block->{state} eq 'missing'
                  ? 'an addable card in the specified missing-block form'
                  : 'a block card with its head and field in the page the reader receives',
                undef );
            next;
        }
        if ( $block->{state} eq 'present' ) {
            # Present cards stand in the rendered document and
            # are judged against its stylesheet; everything
            # else answers to the served one.
            my @served_rules = @RULES;
            my @served_media = @MEDIA_RULES;
            # The rendered ruleset is selected by document, not
            # by rule count: an emptied rendered stylesheet is
            # the ruleset of the document the cards stand in.
            @RULES       = @RENDERED_RULES;
            @MEDIA_RULES = @RENDERED_MEDIA_RULES;
            _check_present_block( $found, $block, $spec );
            @RULES       = @served_rules;
            @MEDIA_RULES = @served_media;
            next;
        }
        _check_prop( 'centre_column', $found, "$label card", 'border',     $spec->{missing_block_style}{border} );
        _check_prop( 'centre_column', $found, "$label card", 'background', $spec->{missing_block_style}{background} );
        my $state_found = _first_descendant( $found,
            sub { _text_of( $_[0] ) eq $block->{head_state_text} } );
        my ($head_el) = grep { ( $_->{attrs}{class} // '' ) =~ /\beditor-block-label\b/ }
          _walk($found);
        if ( !$state_found ) {
            _difference( 'centre_column', "$label head",
                'a block head with background ' . $spec->{missing_block_style}{block_head_background}
                  . ' and the state text "' . $block->{head_state_text} . '"',
                'no block head in the card' );
        }
        elsif ( !$head_el ) {
            # The state text stands but the head element that
            # carries the background does not: name it rather
            # than skipping the background in silence.
            _difference( 'centre_column', "$label head",
                'a block head with background ' . $spec->{missing_block_style}{block_head_background},
                'the state text without a block head element' );
        }
        else {
            _check_prop( 'centre_column', $head_el, "$label head", 'background',
                $spec->{missing_block_style}{block_head_background} );
        }
        my ($field_p) = grep { $_->{tag} eq 'p' } _walk($found);
        _check_text( 'centre_column', "$label field text", $field_p, $block->{field}{text} );
    }
    my @present = grep { $_->{state} eq 'present' } @{ $spec->{blocks} };
    for my $block (@present) {
        next if $card_for{ $block->{name} };
        # Already reported above as missing from the page.
    }
    _check_card_order( $rendered_centre, $spec ) if $rendered_centre;
    return;
}

# The cards' order and membership, judged on the rendered
# centre where every card stands: the names in document order
# against the specification's block order. An extra card (a
# CODE2 the design does not carry) breaks the sequence and is
# named by it.
sub _check_card_order {
    my ( $centre, $spec ) = @_;
    my @found;
    for my $candidate ( _walk($centre) ) {
        my %classes = map { $_ => 1 } split /\s+/, $candidate->{attrs}{class} // '';
        next if !$classes{'editor-block'};
        my ($name_el) =
          grep { ( $_->{attrs}{class} // '' ) =~ /\beditor-block-name\b/ } _walk($candidate);
        # Every card stands in the sequence: labels come from
        # the source's directive lines and can carry any shape,
        # and a card with no label is reported as unlabelled
        # rather than skipped.
        push @found, $name_el ? _direct_text_of($name_el) : '(unlabelled)';
    }
    my @want = map { $_->{name} } @{ $spec->{blocks} };
    _difference( 'centre_column', 'card order',
        join( ', ', @want ), join( ', ', @found ) )
      if join( ',', @found ) ne join( ',', @want );
    return;
}

sub _check_panel {
    my ( $region, $rspec ) = @_;
    my $panel = $region->{right_guidance_panel};
    my $spec  = $rspec->{right_guidance_panel};
    if ( !$panel ) {
        _difference( 'right_guidance_panel', 'the guidance panel', 'the guidance panel', undef );
        return;
    }
    _check_style_hash( 'right_guidance_panel', $panel, 'panel', $spec->{box} );
    my $position = $region->{position};
    my @found_positions;
    for my $element ( @{ $spec->{elements} } ) {
        my $label = "element $element->{order} ($element->{element})";
        my $found;
        if ( $element->{element} eq 'h2' || $element->{element} eq 'h3' ) {
            ($found) = grep {
                $_->{tag} eq $element->{element} && _text_of($_) eq $element->{text}
            } _walk($panel);
            if ( !$found ) {
                my ($any) = grep { $_->{tag} eq $element->{element} } _walk($panel);
                _difference( 'right_guidance_panel', "$label text", $element->{text},
                    $any ? _text_of($any) : undef );
                next;
            }
            _check_style_hash( 'right_guidance_panel', $found, $label,
                $spec->{text_style}{ $element->{element} } )
              if $spec->{text_style}{ $element->{element} };
        }
        elsif ( $element->{element} =~ /^div\.(check|alert)$/ ) {
            my $background = $element->{style}{background};
            ($found) = grep {
                my $bg = _effective( $_, 'background' );
                defined $bg && _norm_value($bg) eq _norm_value($background);
            } _walk($panel);
            if ( !$found ) {
                _difference( 'right_guidance_panel', $label,
                    'a box with background ' . $background, undef );
                next;
            }
            _check_style_hash( 'right_guidance_panel', $found, $label, $element->{style} );
            _check_text( 'right_guidance_panel', $label, $found, $element->{text} );
        }
        elsif ( $element->{element} eq 'ol' ) {
            ($found) = grep { $_->{tag} eq 'ol' } _walk($panel);
            if ( !$found ) {
                _difference( 'right_guidance_panel', $label,
                    'an ordered list: ' . join( ', ', @{ $element->{items} } ), undef );
                next;
            }
            my @items = map { _text_of($_) } grep { $_->{tag} eq 'li' } @{ $found->{children} };
            _difference( 'right_guidance_panel', "$label items",
                join( ', ', @{ $element->{items} } ), join( ', ', @items ) )
              if join( ',', @items ) ne join( ',', @{ $element->{items} } );
            if ( my $pli = $spec->{text_style}{paragraph_and_list_item} ) {
                for my $li ( grep { $_->{tag} eq 'li' } @{ $found->{children} } ) {
                    _check_style_hash( 'right_guidance_panel', $li, 'list item', $pli );
                }
            }
            _check_prop( 'right_guidance_panel', $found, $label, 'margin',
                $spec->{text_style}{list}{margin} );
            _check_prop( 'right_guidance_panel', $found, $label, 'padding_left',
                $spec->{text_style}{list}{padding_left} );
        }
        elsif ( $element->{element} eq 'p' ) {
            ($found) = grep {
                $_->{tag} eq 'p' && _text_of($_) eq $element->{text}
            } _walk($panel);
            if ( !$found ) {
                _difference( 'right_guidance_panel', "$label text", $element->{text}, undef );
                next;
            }
            if ( my $pli = $spec->{text_style}{paragraph_and_list_item} ) {
                _check_style_hash( 'right_guidance_panel', $found, 'paragraph', $pli );
            }
        }
        push @found_positions, $position->{$found} if $found;
    }
    my @children = grep { $_->{tag} ne '#text' } @{ $panel->{children} };
    _difference( 'right_guidance_panel', 'element count',
        scalar( @{ $spec->{elements} } ) . ' elements',
        scalar(@children) . ' elements' )
      if @children != @{ $spec->{elements} };
    for my $i ( 1 .. $#found_positions ) {
        if ( $found_positions[$i] < $found_positions[ $i - 1 ] ) {
            _difference( 'right_guidance_panel', 'element order',
                'the nine elements in the design order',
                'elements out of order in the panel' );
            last;
        }
    }
    return;
}

sub _check_note_strip {
    my ( $region, $rspec ) = @_;
    my $note = $region->{note_strip};
    my $spec = $rspec->{note_strip};
    if ( $note && ( _effective( $note, 'display' ) // '' ) =~ /^(?:none|contents)$/ ) {
        _difference( 'note_strip', 'the note strip',
            'the strip below the layout with the heading "' . $spec->{heading}{text} . '"',
            'display: ' . _effective( $note, 'display' ) . ' - the strip generates no box' );
        return;
    }
    if ( !$note ) {
        _difference( 'note_strip', 'the note strip',
            'the strip below the layout with the heading "' . $spec->{heading}{text} . '"',
            undef );
        return;
    }
    _check_style_hash( 'note_strip', $note, 'note strip', $spec->{box} );
    my ($heading) = grep { $_->{tag} eq 'h2' } _walk($note);
    _check_text( 'note_strip', 'note heading', $heading, $spec->{heading}{text} );
    _check_style_hash( 'note_strip', $heading, 'note heading', $spec->{heading} ) if $heading;
    my @paragraphs = grep { $_->{tag} eq 'p' } _walk($note);
    for my $i ( 0 .. $#{ $spec->{paragraphs} } ) {
        my $want = $spec->{paragraphs}[$i];
        my $have = $paragraphs[$i];
        if ( !$have ) {
            _difference( 'note_strip', "paragraph " . ( $i + 1 ), $want->{label} . ' ' . $want->{text}, undef );
            next;
        }
        _check_text( 'note_strip', "paragraph " . ( $i + 1 ), $have, $want->{label} . ' ' . $want->{text} );
    }
    _difference( 'note_strip', 'paragraph count',
        $spec->{counts}{paragraphs} . ' paragraphs',
        scalar(@paragraphs) . ' paragraphs' )
      if @paragraphs != $spec->{counts}{paragraphs};
    return;
}

# The grid columns the specification assigns the three
# regions (placement.column), judged on the layout's element
# children: the child holding each region must stand in its
# column, so an extra grid child pushing a region across is
# named even though the regions' relative order is unchanged.
# The items a grid container lays out, in document order: an
# element child stands as itself, a non-whitespace text run
# stands as an anonymous item, and a display: contents child
# generates no box of its own - its children stand in its
# place, recursively. Whitespace-only text creates no item.
sub _grid_items {
    my ($node) = @_;
    my @items;
    my $run_open = 0;
    for my $child ( @{ $node->{children} } ) {
        if ( $child->{tag} eq '#text' ) {
            # Contiguous text - interrupted only by what
            # generates nothing, such as a comment - is one
            # run and forms a single anonymous item.
            if ( ( $child->{text} // '' ) =~ /\S/ ) {
                push @items, $child if !$run_open;
                $run_open = 1;
            }
            next;
        }
        $run_open = 0;
        my $display = _computed($child)->{display} // '';
        if ( $display eq 'contents' ) {
            push @items, _grid_items($child);
            next;
        }
        push @items, $child;
    }
    return @items;
}

sub _check_grid_columns {
    my ( $region, $rspec ) = @_;
    my $layout = $region->{layout};
    return if !$layout;
    my @children = _grid_items($layout);
    # Placement is what the browser lays out, not markup order
    # alone: the grid items are sequenced by their effective
    # order value, markup order breaking ties. An explicit
    # grid-column or grid-row placement is beyond what this
    # checker resolves, so it is named rather than passed in
    # silence.
    my @placed;
    for my $i ( 0 .. $#children ) {
        # An anonymous text item carries no style of its own.
        my $style = $children[$i]{tag} eq '#text' ? {} : _computed( $children[$i] );
        # A child that does not participate - display: none, or
        # taken out of flow - occupies no grid cell, stands
        # outside the sequence, and carries no placement to
        # name.
        next if ( $style->{display} // '' ) eq 'none';
        next if ( $style->{position} // '' ) eq 'absolute'
          || ( $style->{position} // '' ) eq 'fixed';
        _difference( 'layout', 'grid placement',
            'placement by order and markup position',
            'an explicit grid placement the checker does not resolve' )
          if $style->{'grid-column'} || $style->{'grid-row'}
          || $style->{'grid-column-start'} || $style->{'grid-column-end'}
          || $style->{'grid-row-start'} || $style->{'grid-row-end'}
          || $style->{'grid-area'};
        my $ord = $style->{order};
        $ord = 0 if !defined $ord || $ord !~ /^[+-]?\d+$/;
        push @placed, [ $ord + 0, $i, $children[$i] ];
    }
    my @sequence = map { $_->[2] } sort { $a->[0] <=> $b->[0] || $a->[1] <=> $b->[1] } @placed;
    for my $name (qw(left_rail centre_column right_guidance_panel)) {
        my $node = $region->{$name};
        next if !$node;
        my $want = $rspec->{$name}{placement}{column};
        next if !defined $want;
        my ($holder) = grep { _contains( $_, $node ) } @sequence;
        if ( !$holder ) {
            _difference( $name, 'grid column', "column $want",
                'no participating grid item' );
            next;
        }
        my $index = 0;
        $index++ while $index < @sequence && $sequence[$index] != $holder;
        _difference( $name, 'grid column', "column $want", 'column ' . ( $index + 1 ) )
          if $index + 1 != $want;
    }
    return;
}

sub _check_page {
    my ( $region, $rspec ) = @_;
    _check_style_hash( 'page', $region->{body}, 'body', $spec->{page}{body} );
    my $position = $region->{position};
    my @order    = @{ $spec->{page}{region_order} };
    my @present  = grep { $region->{$_} } @order;
    if ( @present != @order ) {
        my @missing = grep { !$region->{$_} } @order;
        _difference( 'page', 'regions present',
            'all the specified regions: ' . join( ', ', @order ),
            'missing: ' . join( ', ', @missing ) );
    }
    for my $i ( 1 .. $#present ) {
        if ( $position->{ $region->{ $present[$i] } } < $position->{ $region->{ $present[ $i - 1 ] } } ) {
            _difference( 'page', 'region order',
                join( ', ', @order ), 'regions out of order on the page' );
            last;
        }
    }
    # The visible order of the page-level regions: they are
    # items of the page's column flex container, so a flex
    # order value moves a region without moving it in the
    # DOM. The items are the top bar, the workspace (which
    # holds the rail, centre and panel) and the note strip
    # when the specification carries one, sequenced by their
    # effective order, DOM position breaking ties.
    my %item_name = ( top_bar => 'top bar', layout => 'workspace', note_strip => 'note strip' );
    my @items;
    my @expected;
    for my $name (qw(top_bar layout note_strip)) {
        my $node = $region->{$name} or next;
        push @expected, $item_name{$name};
        my $item = $node;
        while ( $item->{parent} && $item->{parent}{tag} ne 'main'
            && $item->{parent}{tag} ne 'body' && $item->{parent}{tag} ne '#root' ) {
            $item = $item->{parent};
        }
        my $ord = _computed($item)->{order};
        $ord = 0 if !defined $ord || $ord !~ /^[+-]?\d+$/;
        push @items, [ $ord + 0, $position->{$item} // 0, $item_name{$name}, $item ];
    }
    if ( @items >= 2 ) {
        my @visible = map { $_->[2] } sort { $a->[0] <=> $b->[0] || $a->[1] <=> $b->[1] } @items;
        # The container's direction decides what the sorted
        # sequence means on the page: in a column-reverse flex
        # the visual top-to-bottom order is the reverse of the
        # sorted sequence.
        my ($main) = grep { $_->{tag} eq 'main' } _walk( $region->{body} );
        my $main_style = $main ? _computed($main) : {};
        my $display = $main_style->{display} // '';
        if ( $display eq 'grid' || $display eq 'inline-grid' ) {
            # A grid container sequences its items in
            # order-modified document order, without any flex
            # direction semantics - except that an item with a
            # definite row placement stands in that row, and
            # order governs only the auto-placed remainder,
            # which flows into the rows the placed items leave.
            my ( %by_row, @auto );
            for my $entry (@items) {
                my $row = _computed( $entry->[3] )->{'grid-row'};
                my $start;
                if ( defined $row ) {
                    ($start) = split m{/}, $row;
                    $start =~ s/^\s+|\s+$//g;
                    $start = ( $start =~ /^\d+$/ && $start >= 1 ) ? $start + 0 : undef;
                }
                if ( defined $start && !exists $by_row{$start} ) { $by_row{$start} = $entry->[2]; }
                else { push @auto, $entry; }
            }
            my @auto_sorted = map { $_->[2] } sort { $a->[0] <=> $b->[0] || $a->[1] <=> $b->[1] } @auto;
            my @grid_visible;
            my $previous = 0;
            for my $row ( sort { $a <=> $b } keys %by_row ) {
                my $gap = $row - $previous - 1;
                while ( $gap-- > 0 && @auto_sorted ) { push @grid_visible, shift @auto_sorted; }
                push @grid_visible, $by_row{$row};
                $previous = $row;
            }
            push @grid_visible, @auto_sorted;
            _difference( 'page', 'visible region order',
                join( ', ', @expected ), join( ', ', @grid_visible ) )
              if join( ',', @grid_visible ) ne join( ',', @expected );
        }
        if ( $display eq 'flex' || $display eq 'inline-flex' ) {
        my $direction = $main_style->{'flex-direction'} // 'row';
        if ( $direction =~ /^row/ ) {
            _difference( 'page', 'visible region order',
                join( ', ', @expected ),
                "flex-direction: $direction - the regions stand side by side, not stacked" );
            return;
        }
        @visible = reverse @visible if $direction eq 'column-reverse';
        _difference( 'page', 'visible region order',
            join( ', ', @expected ), join( ', ', @visible ) )
          if join( ',', @visible ) ne join( ',', @expected );
        }
    }
    return;
}

# ---------------------------------------------------------------------------
# The conformance run: serve, parse, identify, judge.

# Ruled exceptions: differences a ruling has decided stand. Each
# entry names the divergence and carries its ruling; a difference
# it matches is reported as accounted, never counted as a
# failure. The match is the difference line itself, exactly - if
# the page or the design moves so the line reads differently,
# the exception stops accounting and the difference stands
# unaccounted until the exception is re-ruled or retired.
my @RULED_EXCEPTIONS = (
    {
        name  => 'the Play control in the top bar',
        match => qr/^top_bar: buttons - design says '1 \(Save page\)', page has '2 \(Play, Save page\)'$/,
        ruling =>
          'Ruled divergence on issue 349\'s record: the Play control stands in the top bar by ruling. The composed specification (issue 373 arbitration) carries one button there, Save page, and records Play as standing outside it as the product chrome control it always was.',
    },
);

sub _partition_differences {
    my ($differences) = @_;
    my ( @unaccounted, @accounted );
    for my $line (@$differences) {
        my ($exception) = grep { $line =~ $_->{match} } @RULED_EXCEPTIONS;
        if ($exception) { push @accounted, [ $line, $exception ] }
        else            { push @unaccounted, $line }
    }
    return ( \@unaccounted, \@accounted );
}

# Parse and region identification for a second document (the
# rendered page), without touching the stylesheet rules or the
# difference list of the run in progress.

# The attributes of one tag text, read by the same reader the
# document parser uses, so a synthetic node (the body of either
# document) carries every attribute the matcher may name.
sub _tag_attrs {
    my ($tag_text) = @_;
    my ($attr_text) = $tag_text =~ /^[<]?[a-zA-Z0-9]+(.*)>?$/s;
    $attr_text //= '';
    my %attrs;
    while ( $attr_text =~ /([a-zA-Z][a-zA-Z0-9-]*)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>]+)))?/g ) {
        $attrs{ lc $1 } = defined $2 ? $2 : defined $3 ? $3 : defined $4 ? $4 : '';
    }
    return %attrs;
}

sub _tag_end {
    my ( $html, $lt ) = @_;
    my $quote;
    for ( my $i = $lt + 1; $i < length $html; $i++ ) {
        my $ch = substr( $html, $i, 1 );
        if ( defined $quote ) {
            $quote = undef if $ch eq $quote;
            next;
        }
        if ( $ch eq '"' || $ch eq "'" ) { $quote = $ch; next; }
        return $i if $ch eq '>';
    }
    return -1;
}

sub _body_parts {
    my ($html) = @_;
    my $lt = index( lc $html, '<body' );
    return ( undef, '' ) if $lt < 0;
    my $gt = _tag_end( $html, $lt );
    return ( undef, '' ) if $gt < 0;
    my $tag = substr( $html, $lt, $gt - $lt + 1 );
    my $close = rindex( lc $html, '</body>' );
    my $inner = $close > $gt ? substr( $html, $gt + 1, $close - $gt - 1 ) : '';
    return ( $tag, $inner );
}

sub _identify_regions_from_html {
    my ($html) = @_;
    my ( $body_tag, $body_html ) = _body_parts($html);
    $body_html =~ s/<script\b.*?<\/script>//gs;
    my $root = _parse_dom($body_html);
    my %body_attrs = $body_tag ? _tag_attrs($body_tag) : ();
    my $body_node = { tag => 'body', attrs => \%body_attrs, children => [], text => '', parent => $root };
    $body_node->{children} = $root->{children};
    $_->{parent} = $body_node for @{ $body_node->{children} };
    $root->{children} = [$body_node];
    # Identification reads the document's own stylesheet: the
    # page's scripts may have renamed the very classes the
    # served rules name, and the rendered grid stands under
    # its live selectors or not at all.
    my $style = join "\n", $html =~ /<style[^>]*>(.*?)<\/style>/gs;
    my @doc_rules = _parse_rules( $style // '' );
    my @served_rules = @RULES;
    my @served_media = @MEDIA_RULES;
    @RULES       = grep { !defined $_->{media} } @doc_rules;
    @MEDIA_RULES = grep { defined $_->{media} } @doc_rules;
    my $region = _identify_regions( $root, $body_node );
    @RULES       = @served_rules;
    @MEDIA_RULES = @served_media;
    return $region;
}

sub _conformance_differences {
    my ( $html, $rendered_html ) = @_;
    my $style = join "\n", $html =~ /<style[^>]*>(.*?)<\/style>/gs;
    @ALL_RULES   = _parse_rules( $style // '' );
    @RULES       = grep { !defined $_->{media} } @ALL_RULES;
    @MEDIA_RULES = grep { defined $_->{media} } @ALL_RULES;
    # The rendered document carries its own stylesheet, which
    # the page's scripts may have changed after serving: the
    # present cards are judged against the rules of the
    # document they stand in.
    @RENDERED_RULES       = ();
    @RENDERED_MEDIA_RULES = ();
    if ( defined $rendered_html ) {
        my $rstyle = join "\n", $rendered_html =~ /<style[^>]*>(.*?)<\/style>/gs;
        @RENDERED_RULES       = grep { !defined $_->{media} } _parse_rules( $rstyle // '' );
        @RENDERED_MEDIA_RULES = grep { defined $_->{media} } _parse_rules( $rstyle // '' );
    }
    my ( $body_tag, $body_html ) = _body_parts($html);
    $body_html =~ s/<script\b.*?<\/script>//gs;
    my $root = _parse_dom($body_html);
    my %body_attrs = $body_tag ? _tag_attrs($body_tag) : ();
    my $body_node = { tag => 'body', attrs => \%body_attrs, children => [], text => '', parent => $root };
    # The body element parents the parsed content, so inherited
    # properties resolve through it to the body rule.
    $body_node->{children} = $root->{children};
    $_->{parent} = $body_node for @{ $body_node->{children} };
    $root->{children} = [$body_node];
    my $region = _identify_regions( $root, $body_node );
    @DIFFERENCES = ();
    _check_page( $region, $spec );
    _check_layout( $region, $spec->{regions} );
    _check_grid_columns( $region, $spec->{regions} );
    _check_top_bar( $region, $spec->{regions} );
    _check_left_rail( $region, $spec->{regions} );
    my $rendered_centre;
    if ( defined $rendered_html ) {
        my $rendered_region = _identify_regions_from_html($rendered_html);
        $rendered_centre = $rendered_region->{centre_column}
          if $rendered_region;
    }
    _check_centre_column( $region, $spec->{regions}, $rendered_centre,
        defined $rendered_html );
    _check_panel( $region, $spec->{regions} );
    # The note strip is judged only when the specification
    # carries the region (issue 374): a specification without
    # the region reports nothing for it, and a specification
    # carrying it still reports the strip missing from a page
    # that has none.
    _check_note_strip( $region, $spec->{regions} )
      if $spec->{regions}{note_strip};
    return ( \@DIFFERENCES, $region );
}

# ---------------------------------------------------------------------------

my $html = _serve_fresh_page();
ok( length($html) > 0, 'the fresh editor page serves' );

my $rendered_html = _render_page($html);
ok( defined $rendered_html && length($rendered_html) > 0,
    'the script-executing read is staged: the conformance gate requires the rendered page (node and jsdom)' );

my ( $differences, $region ) = _conformance_differences( $html, $rendered_html );
ok( $region->{top_bar},  'the top bar is identified by its role' );
ok( $region->{layout},   'the three-column layout is identified by its role' );
ok( $region->{left_rail}, 'the left rail is identified by its role' );
ok( $region->{centre_column}, 'the centre column is identified by its role' );
ok( $region->{right_guidance_panel}, 'the guidance panel is identified by its role' );
my ( $unaccounted, $accounted ) = _partition_differences($differences);
diag("issue 349 conformance difference: $_") for @$unaccounted;
diag("issue 349 ruled exception (accounted): $_->[0] - $_->[1]{ruling}")
  for @$accounted;
is( scalar(@$unaccounted), 0,
    'the built Editor Workspace conforms to the issue 349 specification, with no unaccounted differences' );
is( scalar( grep { $_->[1]{name} eq 'the Play control in the top bar' } @$accounted ),
    1, 'the ruled Play exception is observed standing in the top bar' );

subtest 'the checker catches a staged drift' => sub {
    my $drifted = $html;
    my $done = $drifted =~ s/#1f2f42/#1f2f43/;
    ok( $done, 'the rail background drift is staged' );
    my ($drift_differences) = _conformance_differences($drifted);
    ok( ( grep { /left_rail: rail background/ } @$drift_differences ),
        'the checker names the staged rail background drift' );

    my $drifted_text = $html;
    $done = $drifted_text =~
      s/Start your first page - here is what you actually have/Start your first page - drifted/;
    ok( $done, 'the introduction heading drift is staged' );
    my ($text_differences) = _conformance_differences($drifted_text);
    ok( ( grep { /centre_column: introduction heading text/ } @$text_differences ),
        'the checker names the staged introduction heading drift' );
};

subtest 'the render driver waits for a built card, not the served placeholders' => sub {
    plan skip_all => 'the script-executing read is not staged in this run'
      if !defined $rendered_html;
    # A page whose blocks container carries only the served
    # missing-block placeholders and no script to build the
    # present cards: the driver must not report it rendered.
    my $static_page = '<!DOCTYPE html><html><head><title>t</title></head>'
      . '<body><div class="editor-blocks" id="instruction-blocks">'
      . '<div class="editor-block editor-block-missing">HEAD</div>'
      . '<div class="editor-block editor-block-missing">HTML</div>'
      . '</div></body></html>';
    my $rendered = _render_page($static_page);
    ok( !defined $rendered,
        'a placeholders-only page is not reported as rendered' );
    my $status = eval { _last_render_status() };
    is( $status, 3 << 8,
        'the placeholders-only run is the readiness timeout (exit 3), not any failure' );
};

subtest 'the cascade pins: state rules, importance, longhands, media precedence' => sub {
    # Hover: a state rule must not satisfy the base cascade. The
    # rail background drifts, and a hover rule carrying the
    # design colour is appended; the difference must still be
    # named.
    my $hover = $html;
    $hover =~ s/#1f2f42/#1f2f43/;
    $hover =~ s{</style>}{.editor-rail:hover { background: #1f2f42; }</style>};
    my ($hover_diffs) = _conformance_differences($hover);
    ok( ( grep { /^left_rail: rail background/ } @$hover_diffs ),
        'a hover rule does not mask a base background drift' );

    # Importance: an !important element rule beats the class
    # rule in the browser; the checker must name the change.
    my $imp = $html;
    $imp =~ s{</style>}{nav { background: #ff0000 !important; }</style>};
    my ($imp_diffs) = _conformance_differences($imp);
    ok( ( grep { /^left_rail: rail background .*#ff0000/ } @$imp_diffs ),
        'an !important declaration wins the cascade in the checker' );

    # Box longhand: a later padding-left overrides the
    # shorthand's left component.
    my $box = $html;
    $box =~ s{</style>}{.editor-rail { padding-left: 0; }</style>};
    my ($box_diffs) = _conformance_differences($box);
    ok( ( grep { /^left_rail: rail padding-left/ } @$box_diffs ),
        'a winning box longhand is consulted for a shorthand check' );

    # Background longhand: a later background-color overrides
    # the background shorthand's colour.
    my $bg = $html;
    $bg =~ s{</style>}{.editor-rail { background-color: #ff0000; }</style>};
    my ($bg_diffs) = _conformance_differences($bg);
    ok( ( grep { /^left_rail: rail background .*#ff0000/ } @$bg_diffs ),
        'a winning background-color is resolved against the shorthand' );

    # Media precedence: a later 900px rule restoring three
    # columns defeats the stacking rule; the checker must name
    # the missing stack.
    my $media = $html;
    $media =~ s{</style>}{\@media (max-width: 900px) { .editor-workspace { display: grid; grid-template-columns: 240px minmax(0, 1fr) 300px; } }</style>};
    my ($media_diffs) = _conformance_differences($media);
    ok( ( grep { /^layout: responsive rule/ } @$media_diffs ),
        'media rule precedence is resolved before the stacking judgement' );
};

subtest 'the top bar checks the specified buttons even when the count differs' => sub {
    # An extra control stands in the bar, so the count differs;
    # the Save page background drift must still be named.
    my $mutated = $html;
    my $done = $mutated =~ s/(<button type="button" id="editor-save-button">)/<button type="button">Export<\/button>$1/;
    ok( $done, 'the extra control is staged' );
    $mutated =~ s/(<\/style>)/#editor-save-button { background: #2273c3; }\n$1/;
    my ($diffs) = _conformance_differences($mutated);
    ok( ( grep { /^top_bar: buttons/ } @$diffs ),
        'the differing count is named' );
    ok( ( grep { /^top_bar: button 1 background/ } @$diffs ),
        'the Save page button is style-checked while the count differs' );
};

subtest 'the rail checks the entry display and text decoration, and counts its contents' => sub {
    my $mutated = $html;
    my $done = $mutated =~ s/(\.editor-rail-entry \{[^}]*text-decoration: )none/$1underline/s;
    ok( $done, 'the entry text decoration drift is staged' );
    my ($diffs) = _conformance_differences($mutated);
    ok( ( grep { /^left_rail: entry 1 \(TITLE\) text-decoration/ } @$diffs ),
        'the entry text-decoration is checked against the specification' );

    my $extra = $html;
    my $done2 = $extra =~ s{</nav>}{<p>An extra paragraph in the rail.</p></nav>};
    ok( $done2, 'the extra rail paragraph is staged' );
    my ($extra_diffs) = _conformance_differences($extra);
    ok( ( grep { /^left_rail: rail contents/ } @$extra_diffs ),
        'extra direct content in the rail is named' );
};

subtest 'the missing block head background is compared' => sub {
    my $mutated = $html;
    my $done = $mutated =~ s/#e3eefb/#e3eefc/;
    ok( $done, 'the missing head background drift is staged' );
    my ($diffs) = _conformance_differences($mutated);
    ok( ( grep { /^centre_column: block HEAD \(missing\) head background/ } @$diffs ),
        'the missing block head background is named when it drifts' );
};

subtest 'the present blocks are judged on the rendered page' => sub {
    plan skip_all => 'the script-executing read is not staged in this run'
      if !defined $rendered_html;
    my $value = $rendered_html;
    my $done = $value =~ s/value="Developer Dashboard"/value="Another Title"/;
    ok( $done, 'the TITLE value drift is staged in the rendered page' );
    my ($value_diffs) = _conformance_differences( $html, $value );
    ok( ( grep { /^centre_column: block TITLE \(present\) field value/ } @$value_diffs ),
        'the present input value is compared' );

    my $state = $rendered_html;
    my $done2 = $state =~ s/Present - empty, first line labels the block/Present - full/;
    ok( $done2, 'the STASH head state drift is staged in the rendered page' );
    my ($state_diffs) = _conformance_differences( $html, $state );
    ok( ( grep { /^centre_column: block STASH \(present\) head state/ } @$state_diffs ),
        'the present head state text is compared' );
};

subtest 'present cards are judged against the rendered stylesheet' => sub {
    plan skip_all => 'the script-executing read is not staged in this run'
      if !defined $rendered_html;
    my $rsheet = $rendered_html;
    my $done = $rsheet =~ s/(<\/style>)/.editor-overlay { color: #ff0000; }\n$1/;
    ok( $done, 'the rendered stylesheet drift is staged' );
    my ($rsheet_diffs) = _conformance_differences( $html, $rsheet );
    ok( ( grep { /^centre_column: block STASH \(present\) field color/ } @$rsheet_diffs ),
        'a colour set in the rendered stylesheet is judged' );
    my $ssheet = $html;
    my $done2 = $ssheet =~ s/(<\/style>)/.editor-overlay { color: #ff0000; }\n$1/;
    ok( $done2, 'the served stylesheet drift is staged' );
    my ($ssheet_diffs) = _conformance_differences( $ssheet, $rendered_html );
    ok( !( grep { /^centre_column: block STASH \(present\) field color/ } @$ssheet_diffs ),
        'a colour set only in the served stylesheet does not reach the rendered cards' );
};

subtest 'the card order and extra cards are judged' => sub {
    # Staged at the checker's boundary (the region order pin's
    # shape): a centre whose cards stand out of order with an
    # extra CODE2 card. The eval keeps the pin a clean failure
    # while the check does not exist yet.
    my $fragment = '<div>'
      . '<div class="editor-block"><div class="editor-block-label"><span class="editor-block-name">HEAD</span></div></div>'
      . '<div class="editor-block"><div class="editor-block-label"><span class="editor-block-name">TITLE</span></div></div>'
      . '<div class="editor-block"><div class="editor-block-label"><span class="editor-block-name">CODE2</span></div></div>'
      . '</div>';
    my $centre = _parse_dom($fragment);
    @DIFFERENCES = ();
    eval { _check_card_order( $centre, $spec->{regions}{centre_column} ) };
    ok( ( grep { /^centre_column: card order/ } @DIFFERENCES ),
        'a reordered card set with an extra card is named' );
    SKIP: {
        skip 'the script-executing read is not staged in this run', 1
          if !defined $rendered_html;
        my ($real_diffs) = _conformance_differences( $html, $rendered_html );
        ok( !( grep { /^centre_column: card order/ } @$real_diffs ),
            'the built page carries the cards in the specified order' );
    }
};

# The note strip fixture (issue 473): the shipped
# specification no longer carries the note_strip region -
# issue 473 removed it, restoring the issue 368 position -
# so the subtests below that judge the checker's note
# strip machinery carry the region themselves, as it
# stood in the specification, and swap it in for their
# runs. The checker follows the specification (issue
# 374): the machinery is judged against a specification
# carrying the region, and the shipped specification
# without it judges nothing for the strip.
my $note_strip_region = {
    name           => 'note_strip',
    role           => 'The design note strip under the layout - what the design changes, what it keeps, and its cost or risk',
    mock_selector  => 'section.note',
    identification => 'The full-width strip below the three-column layout, identified by role (the design note), not by class name',
    placement      => { position => 'Below the layout, full width', order_on_page => 'after the layout' },
    box            => {
        background  => '#fffbe8',
        border_top  => '3px solid #c9a227',
        padding     => '16px 20px',
        font_size   => '14px',
        line_height => '1.6',
    },
    heading => {
        element   => 'h2',
        text      => 'Note - Proposal 1: Editor Workspace (final draft, aligned to the investigation)',
        font_size => '15px',
        margin    => '0 0 6px',
    },
    paragraphs => [
        {   label => 'What it changes:',
            text  => 'Adds a permanent section rail in true emit order and a guidance panel, shows the real fresh-install starting point (TITLE and STASH only), presents HEAD and HTML as addable missing blocks rather than pretending they are already there, and names HEAD explicitly because Tab never seeds it.',
        },
        {   label => 'What it keeps:',
            text  => 'Block editing, blocks labelled from the first line directive, the full section model, and a single save action.',
        },
        {   label => 'Cost or risk:',
            text  => 'The widest change of the three. The real build needs responsive work so the rail and side panel fold away on narrow screens, and a decision on which sections beyond TITLE, HEAD, HTML and CODE1 are shown as addable in the centre rather than only in the rail.',
        },
    ],
    counts => {
        paragraphs              => 3,
        paragraph_labels_in_order => [ 'What it changes:', 'What it keeps:', 'Cost or risk:' ],
    },
};

# A deep copy of the loaded specification with the
# fixture region carried, in the page order.
sub _spec_with_note_strip {
    my $with = JSON::XS->new->decode( JSON::XS->new->encode($spec) );
    $with->{regions}{note_strip} = $note_strip_region;
    $with->{page}{region_order} = [ @{ $with->{page}{region_order} }, 'note_strip' ];
    return $with;
}

# A page carrying the strip entire, as the shipped page
# carried it before issue 473: the section built from
# the fixture in the page's own emission shape, at the
# foot of main, and its three style rules in the page's
# style. Specimens that rewrite or compete with those
# rules judge against the standing cascade, so the
# fixture page carries both. A page already carrying a
# part stands as served for that part.
sub _page_with_note_strip {
    my ($page) = @_;
    if ( $page !~ /<section class="editor-note">/ ) {
        my $section = '<section class="editor-note"><h2>'
          . $note_strip_region->{heading}{text} . '</h2>'
          . join( '', map { '<p><strong>' . $_->{label} . '</strong> ' . $_->{text} . '</p>' }
                  @{ $note_strip_region->{paragraphs} } )
          . '</section>';
        $page =~ s{</main>}{$section</main>};
    }
    if ( $page !~ /\.editor-note \{/ ) {
        my $rules = ".editor-note {\n"
          . "      background: #fffbe8;\n"
          . "      border-top: 3px solid #c9a227;\n"
          . "      padding: 16px 20px;\n"
          . "      font-size: 14px;\n"
          . "      line-height: 1.6;\n"
          . "      color: #435468;\n"
          . "    }\n"
          . "    .editor-note h2 {\n"
          . "      font-size: 15px;\n"
          . "      margin: 0 0 6px;\n"
          . "      color: #1c2733;\n"
          . "    }\n"
          . "    .editor-note p {\n"
          . "      margin: 0 0 6px;\n"
          . "    }\n    ";
        $page =~ s{</style>}{$rules</style>};
    }
    return $page;
}

subtest 'the panel counts its elements and the note strip counts its paragraphs' => sub {
    my $extra = $html;
    my $done = $extra =~ s{</aside>}{<p>An extra panel paragraph.</p></aside>};
    ok( $done, 'the extra panel element is staged' );
    my ($panel_diffs) = _conformance_differences($extra);
    ok( ( grep { /^right_guidance_panel: element count/ } @$panel_diffs ),
        'an extra panel element is named' );

    # The note half judges the count machinery against the
    # fixture region (issue 473): the shipped specification
    # no longer carries the region, so the specimen page
    # carries the strip by staging and the run swaps the
    # carrying specification in, restoring it after.
    my $tail = substr( $note_strip_region->{paragraphs}[2]{text}, -20 );
    my $extra_note = _page_with_note_strip($html);
    my $done2 = $extra_note =~ s/\Q$tail\E<\/p>/$tail<\/p><p>An extra note paragraph.<\/p>/;
    ok( $done2, 'the extra note paragraph is staged' );
    my $loaded_spec = $spec;
    $spec = _spec_with_note_strip();
    my ($note_diffs) = _conformance_differences($extra_note);
    $spec = $loaded_spec;
    ok( ( grep { /^note_strip: paragraph count/ } @$note_diffs ),
        'an extra note paragraph is named' );
};

subtest 'the note strip is judged only when the specification carries it' => sub {
    # Issue 374, as re-scoped: the note-strip check follows the
    # specification. It judges the strip only when the
    # specification carries the region - reporting it absent
    # from the page when the region is specified - and reports
    # nothing when the region is not specified. Since issue
    # 473 the shipped specification is the not-specified
    # shape, and the specified shape is the fixture's.
    my $no_strip = $html;
    $no_strip =~ s/<section class="editor-note">.*?<\/section>//s;
    ok( $no_strip !~ /<section class="editor-note">/,
        'the strip-less page is staged' );

    # The specification without the region is the loaded
    # specification itself (issue 473): the shipped
    # specification carries no note strip region, so its run
    # against the strip-less page reports nothing for it.
    my $without_diffs;
    my $eval_ok = eval { ($without_diffs) = _conformance_differences($no_strip); 1 };
    ok( $eval_ok, 'the region-less specification run completes' );
    ok( $eval_ok && !( grep { /^note_strip:/ } @$without_diffs ),
        'a specification without the region reports no note strip difference' );

    # The specification carrying the region is the fixture
    # (issue 473), swapped in for these runs: the loaded
    # specification is a file-scope lexical the checker
    # closes over, and a lexical cannot be localized from
    # inside a subtest, so it is swapped by assignment and
    # restored on every path out. Read against the same
    # strip-less page, the carried region still reports the
    # strip missing.
    my $loaded_spec = $spec;
    $spec = _spec_with_note_strip();
    my ($carried_diffs) = _conformance_differences($no_strip);
    ok( ( grep { /^note_strip: the note strip/ } @$carried_diffs ),
        'a specification carrying the region still reports the strip missing' );

    # And with the strip standing on the page, the carried
    # region judges it present: no note strip difference.
    my ($present_diffs) = _conformance_differences( _page_with_note_strip($html) );
    $spec = $loaded_spec;
    ok( !( grep { /^note_strip:/ } @$present_diffs ),
        'the standing strip is judged present under the carried region' );
};

subtest 'the held present-block mappings are judged as ruled' => sub {
    # The effective separation: the stack's inner margin drifts.
    my $margin = $rendered_html;
    my $done = $margin =~ s/(\.editor-stack \{\s*margin: )12px/${1}10px/s;
    ok( $done, 'the stack margin drift is staged' );
    my ($margin_diffs) = _conformance_differences( $html, $margin );
    ok( ( grep { /^centre_column: block STASH \(present\) card margin-bottom/ } @$margin_diffs ),
        'the card separation is judged on the stack margin that provides it' );

    # The monospace stack: a stack carrying none of the design's
    # families must fail the name judgement.
    my $mono = $rendered_html;
    my $done2 = $mono =~ s/(font: 600 12px\/1\.4 )Menlo, Consolas, "Courier New", monospace/${1}Verdana, sans-serif/;
    ok( $done2, 'the name font stack drift is staged' );
    my ($mono_diffs) = _conformance_differences( $html, $mono );
    ok( ( grep { /^centre_column: block TITLE \(present\) head name font-family/ } @$mono_diffs ),
        'a stack without the design family fails the name judgement' );

    # The measured line height: the editor's line height drifts
    # outside the tolerance.
    my $lh = $rendered_html;
    my $done3 = $lh =~ s/line-height: 21px/line-height: 30px/;
    ok( $done3, 'the editor line height drift is staged' );
    my ($lh_diffs) = _conformance_differences( $html, $lh );
    ok( ( grep { /^centre_column: block STASH \(present\) field line-height/ } @$lh_diffs ),
        'a line height outside the tolerance is named' );

    # The visible surface: the overlay's colour drifts from
    # the design's dark-editor value.
    my $colour = $rendered_html;
    my $done4 = $colour =~ s/(\.editor-overlay \{[^}]*color: )#e6edf3/${1}#e6edf4/s;
    ok( $done4, 'the overlay colour drift is staged' );
    my ($colour_diffs) = _conformance_differences( $html, $colour );
    ok( ( grep { /^centre_column: block STASH \(present\) field color/ } @$colour_diffs ),
        'the STASH field is judged on its overlay surface' );

    SKIP: {
        skip 'the script-executing read is not staged in this run', 3
          if !defined $rendered_html;
        # The empty state: the standing page carries the
        # placeholder text on the field's visible surface, and
        # no difference stands; with the placeholder removed
        # from the rendered overlay, the difference is named.
        my ($standing_diffs) = _conformance_differences( $html, $rendered_html );
        ok( !( grep { /^centre_column: block STASH \(present\) field empty state/ } @$standing_diffs ),
            'the empty state carrying the placeholder text is not named' );
        my $without_text = $rendered_html;
        my $done5 = $without_text =~ s/<span class="editor-overlay-placeholder">[^<]*<\/span>//;
        ok( $done5, 'the placeholder is staged out of the overlay' );
        my ($without_diffs) = _conformance_differences( $html, $without_text );
        ok( ( grep { /^centre_column: block STASH \(present\) field empty state/ } @$without_diffs ),
            'the empty state without the placeholder text is named' );
    }
};

subtest 'the cascade reads combinators, later style blocks and duplicate declarations truly' => sub {
    # Duplicate declarations in one rule: the important first
    # value stands against the later normal one; among equals
    # the later wins.
    my $dup = $html;
    my $done = $dup =~ s/(<\/style>)/nav { background: #1f2f42 !important; background: #ff0000; }\n$1/;
    ok( $done, 'the duplicate declaration rule is staged' );
    my ($dup_diffs) = _conformance_differences($dup);
    ok( !( grep { /^left_rail: rail background/ } @$dup_diffs ),
        'an important declaration is not displaced by a later normal one in its own rule' );
    my $dup2 = $html;
    $dup2 =~ s/(<\/style>)/nav { background: #ff0000 !important; background: #00ff00 !important; }\n$1/;
    my ($dup2_diffs) = _conformance_differences($dup2);
    ok( ( grep { /^left_rail: rail background.*#00ff00/ } @$dup2_diffs ),
        'among equally important duplicates the later value wins' );

    # The child combinator: body > .editor-rail styles nothing,
    # because the rail's parent is the workspace grid.
    my $child = $html;
    my $done2 = $child =~ s/\.editor-rail \{/body > .editor-rail {/;
    ok( $done2, 'the child combinator rule is staged' );
    my ($child_diffs) = _conformance_differences($child);
    ok( ( grep { /^left_rail: rail background/ } @$child_diffs ),
        'a child-combinator rule that cannot match leaves the rail unstyled' );

    # A second style block: its declarations win by document
    # order and must reach the cascade.
    my $second = $html;
    my $done3 = $second =~ s/(<\/style>)/$1<style>.editor-rail { background: #ff0000; }<\/style>/;
    ok( $done3, 'the second style block is staged' );
    my ($second_diffs) = _conformance_differences($second);
    ok( ( grep { /^left_rail: rail background.*#ff0000/ } @$second_diffs ),
        'a later style block reaches the cascade' );
};

subtest 'the regions are checked in their grid columns' => sub {
    my $extra = $html;
    my $done = $extra =~ s/(<nav class="editor-rail")/<div>An extra grid child.<\/div>$1/;
    ok( $done, 'the extra grid child is staged' );
    my ($diffs) = _conformance_differences($extra);
    ok( ( grep { /^left_rail: grid column/ } @$diffs ),
        'a region pushed out of its grid column is named' );
};

subtest 'the guidance headings are checked against their text styles' => sub {
    my $drift = $html;
    my $done = $drift =~ s/(\.editor-guide h2 \{[^}]*font-size: )15px/${1}22px/s;
    ok( $done, 'the guidance heading drift is staged' );
    my ($diffs) = _conformance_differences($drift);
    ok( ( grep { /^right_guidance_panel: element 1 \(h2\) font-size/ } @$diffs ),
        'a guidance heading style drift is named' );
};

subtest 'present blocks are judged on the rendered page alone' => sub {
    # Staged at the centre check's boundary: the served centre
    # carries a TITLE card the rendered centre does not, so the
    # served card must not answer for the block.
    my $served = $html;
    my $card = '<div class="editor-block"><div class="editor-block-label">'
      . '<span class="editor-block-name">TITLE</span>'
      . '<span class="editor-block-state">Present</span></div>'
      . '<input class="editor-title-input" value="Served Title"></div>';
    my $done = $served =~ s/(<div class="editor-blocks" id="instruction-blocks">)/$1$card/;
    ok( $done, 'the served TITLE card is staged' );
    my ( undef, $region ) = _conformance_differences($served);
    my $stash_card = '<div class="editor-block"><div class="editor-block-label">'
      . '<span class="editor-block-name">STASH</span>'
      . '<span class="editor-block-state">Present - empty, first line labels the block</span></div>'
      . '<div class="editor-stack"><div class="editor-overlay-viewport">'
      . '<pre class="editor-overlay">STASH:</pre>'
      . '<textarea class="instruction-block-editor">STASH:</textarea>'
      . '</div></div></div>';
    my $rendered_centre =
      _parse_dom( '<div class="editor-blocks">' . $stash_card . '</div>' );
    @DIFFERENCES = ();
    _check_centre_column( $region, $spec->{regions}, $rendered_centre, 1 );
    my @diffs = @DIFFERENCES;
    ok( ( grep { /^centre_column: block TITLE \(present\) - / } @diffs ),
        'a present block absent from the rendered page is named as missing there' );
    ok( !( grep { /^centre_column: block TITLE \(present\) field value/ } @diffs ),
        'the served card is not judged in the rendered page\'s place' );
};

subtest 'the render is bounded, its write is checked, and node is found by its platform name' => sub {
    # node.exe alone on the PATH is a usable node.
    my $bindir = tempdir( CLEANUP => 1 );
    my $exe = File::Spec->catfile( $bindir, 'node.exe' );
    open my $efh, '>', $exe or die "cannot stage node.exe: $!";
    print {$efh} "staged\n";
    close $efh;
    chmod 0755, $exe;
    my $found_node = do {
        local $ENV{PATH} = $bindir;
        _find_node();
    };
    is( $found_node, $exe, 'a PATH carrying only node.exe still yields a node' );

    # A page write that cannot complete is a failure, never a
    # launch: /dev/full accepts the open and refuses the bytes.
    SKIP: {
        skip '/dev/full is not available on this machine', 1 if !-e '/dev/full';
        my $wrote = eval { _write_page( '/dev/full', 'x' x 100_000 ) };
        ok( defined $wrote && !$wrote, 'a write that cannot finish reports failure' );
    }

    # A driver that never finishes is bounded by the caller.
    SKIP: {
        my $node = _find_node();
        skip 'node is not available on this machine', 1 if !$node;
        my $dir = tempdir( CLEANUP => 1 );
        my $hang = File::Spec->catfile( $dir, 'hang.js' );
        open my $hfh, '>', $hang or die "cannot stage the hanging driver: $!";
        print {$hfh} "setInterval(() => {}, 1000);\n";
        close $hfh;
        my $page = File::Spec->catfile( $dir, 'page.html' );
        open my $pfh, '>', $page or die "cannot stage the page: $!";
        print {$pfh} "<html></html>\n";
        close $pfh;
        my $started = time();
        my ( $out, $status, $timed_out ) = eval {
            _run_render( $node, $hang, $page, File::Spec->catfile( $dir, 'err.txt' ), 2 );
        };
        my $elapsed = time() - $started;
        ok( $timed_out && $elapsed < 15,
            'a hanging render is terminated at the caller deadline' );
    }
};

subtest 'a render whose child closes its output and lives on is bounded' => sub {
    my $node = _find_node();
    plan skip_all => 'node is not staged for this pin' if !$node;
    my $dir = tempdir( CLEANUP => 1 );
    my $fake = File::Spec->catfile( $dir, 'hanging-driver.js' );
    _write_page( $fake,
        "require('fs').writeSync(1, 'ok');\nrequire('fs').closeSync(1);\nsetTimeout(function () {}, 30000);\n" )
      or die 'cannot stage the hanging driver';
    my $page = File::Spec->catfile( $dir, 'page.html' );
    _write_page( $page, '<html></html>' ) or die 'cannot stage the page';
    my $err = File::Spec->catfile( $dir, 'driver.err' );
    my $started = time();
    my ( $out, $status, $timed_out ) = _run_render( $node, $fake, $page, $err, 2 );
    ok( $timed_out, 'a child that closed its output and lived on is reported as a timeout' );
    ok( time() - $started < 20, 'the caller is not held for the child lifetime' );
};

subtest 'the driver reports a failed output write' => sub {
    my $node = _find_node();
    my $modules = _node_path();
    plan skip_all => 'the render staging is not available for this pin'
      if !$node || !$modules || !-e '/dev/full';
    my $dir = tempdir( CLEANUP => 1 );
    my $page = File::Spec->catfile( $dir, 'page.html' );
    _write_page( $page, $html ) or die 'cannot stage the page';
    local $ENV{NODE_PATH} = $modules;
    my $err = File::Spec->catfile( $dir, 'driver.err' );
    # The same input renders cleanly to a captured output
    # first, so the probe's failure is the write, not the page.
    my ( $base_out, $base_status, $base_timed_out ) = _run_render( $node, $RENDER_DRIVER, $page, $err );
    ok( !$base_timed_out && defined $base_status && $base_status == 0 && length( $base_out // '' ),
        'the probe input renders cleanly under the bounded run' );
    my ( $out, $status, $timed_out ) = _run_render( $node, $RENDER_DRIVER, $page, $err, 30, '/dev/full' );
    ok( !$timed_out && defined $status && $status == ( 5 << 8 ),
        'a failed stdout write ends in the driver status 5, not any nonzero' );
    my $err_text = '';
    if ( open my $efh, '<', $err ) { local $/; $err_text = <$efh> // ''; }
    like( $err_text, qr/could not be written/, 'the write failure diagnostic is carried' );
};

subtest 'the driver serialises an emptied textarea as empty' => sub {
    plan skip_all => 'the script-executing read is not staged in this run'
      if !defined $rendered_html;
    my $page = '<html><body>'
      . '<div id="instruction-blocks"><div class="editor-block">x</div></div>'
      . '<textarea id="note">SERVED TEXT</textarea>'
      . '<script>document.getElementById("note").value = "";</script>'
      . '</body></html>';
    my $rendered = _render_page($page);
    ok( defined $rendered && $rendered !~ /SERVED TEXT/,
        'a textarea the script empties serialises with no text' );
    my ($note_content) = defined $rendered
      ? $rendered =~ /<textarea[^>]*id="note"[^>]*>(.*?)<\/textarea>/s
      : ();
    ok( defined $note_content && $note_content eq '',
        'the emptied textarea itself stands in the rendered page, empty' );
};

subtest 'declaration order within a rule and selector backtracking are honoured' => sub {
    # Within one rule the later declaration wins: padding-left
    # declared before the shorthand takes the shorthand's left.
    my $intra = $html;
    my $done = $intra =~ s/(<\/style>)/.editor-rail { padding-left: 0; padding: 16px 12px; }\n$1/;
    ok( $done, 'the intra-rule order case is staged' );
    my ($intra_diffs) = _conformance_differences($intra);
    ok( !( grep { /^left_rail: rail padding-left/ } @$intra_diffs ),
        'a longhand declared before its shorthand in one rule takes the shorthand value' );
    my $intra2 = $html;
    $intra2 =~ s/(<\/style>)/.editor-rail { padding: 16px 12px; padding-left: 0; }\n$1/;
    my ($intra2_diffs) = _conformance_differences($intra2);
    ok( ( grep { /^left_rail: rail padding-left.*'0'/ } @$intra2_diffs ),
        'a longhand declared after its shorthand in one rule wins' );

    # Backtracking: form > div .editor-block-state matches the
    # state span through the blocks container, not the nearer
    # label div, whose parent is not the form. The pin stages
    # the selector in the RENDERED stylesheet, the sheet the
    # present-card state colour is judged on, with a distinct
    # colour: the diagnostic naming that colour proves the
    # rule both was read and matched through the farther
    # ancestor.
    my $back = $rendered_html;
    my $done3 = $back =~ s/\.editor-block-state \{[^}]*\}/form > div .editor-block-state { color: #00ff00; }/;
    ok( $done3, 'the backtracking selector is staged' );
    my ($back_diffs) = _conformance_differences( $html, $back );
    ok( ( grep { /head state color.*#00ff00/ } @$back_diffs ),
        'a selector matching through a farther ancestor is honoured' );
};

subtest 'the top bar button order is judged apart from the count' => sub {
    # The specification carries one button; its sequence is
    # judged with Play set aside, so a renamed Save page button
    # is a sequence departure even though the count stands.
    my $renamed = $html;
    my $d1 = $renamed =~ s/(<button[^>]*>)Save page<\/button>/${1}Store page<\/button>/;
    ok( $d1, 'the button rename is staged' );
    my ($diffs) = _conformance_differences($renamed);
    ok( ( grep { /^top_bar: button order/ } @$diffs ),
        'a specified button out of its sequence is named' );
};

subtest 'the STASH overlay border is judged as a declared value' => sub {
    my $bordered = $rendered_html;
    my $done = $bordered =~ s/(<\/style>)/.editor-overlay { border: 2px solid red; }\n$1/;
    ok( $done, 'the overlay border is staged' );
    my ($diffs) = _conformance_differences( $html, $bordered );
    ok( ( grep { /^centre_column: block STASH \(present\) field border/ } @$diffs ),
        'a visible border on the overlay is named' );
};

subtest 'a missing block head is reported when its element is gone' => sub {
    my $headless = $html;
    my $done = $headless =~ s/(data-section="HEAD"><div class=")editor-block-label/$1editor-block-headless/;
    ok( $done, 'the headless card is staged' );
    my ($diffs) = _conformance_differences($headless);
    ok( ( grep { /^centre_column: block HEAD \(missing\) head - / } @$diffs ),
        'a card whose head element is gone is named' );
};

subtest 'cards with unexpected labels stand in the card sequence' => sub {
    my $fragment = '<div>'
      . '<div class="editor-block"><div class="editor-block-label"><span class="editor-block-name">TITLE</span></div></div>'
      . '<div class="editor-block"><div class="editor-block-label"><span class="editor-block-name">SECTION 6</span></div></div>'
      . '<div class="editor-block"><div class="editor-block-label"><span class="editor-block-name">HEAD</span></div></div>'
      . '</div>';
    my $centre = _parse_dom($fragment);
    @DIFFERENCES = ();
    _check_card_order( $centre, $spec->{regions}{centre_column} );
    ok( ( grep { /^centre_column: card order.*SECTION 6/ } @DIFFERENCES ),
        'a card labelled SECTION 6 stands in the sequence and is named' );
};

subtest 'grid columns follow placement, not only markup order' => sub {
    my $ordered = $html;
    my $done = $ordered =~ s/(<\/style>)/.editor-guide { order: -1; }\n$1/;
    ok( $done, 'the placement override is staged' );
    my ($diffs) = _conformance_differences($ordered);
    ok( ( grep { /^right_guidance_panel: grid column/ } @$diffs ),
        'a region moved by a placement override is named' );
};

subtest 'the render capture path is derived by suffix, and a launch failure is a staging failure' => sub {
    is( _capture_path('/tmp/abc/driver.err'), '/tmp/abc/driver.err.out',
        'the capture path extends the error path' );
    isnt( _capture_path('C:\Temp\abc\driver.err'), _capture_path('C:\Temp\def\driver.err'),
        'two Windows render directories derive different capture paths' );
    my $node = _find_node();
  SKIP: {
        # Only the launch half needs node; the path assertions
        # above always report their own result.
        skip 'node is not staged for this pin', 2 if !$node;
        my $dir = tempdir( CLEANUP => 1 );
        my $fake_node = File::Spec->catfile( $dir, 'node.exe' );
        _write_page( $fake_node, 'this is not an executable' )
          or die 'cannot stage the fake node';
        my $page = File::Spec->catfile( $dir, 'page.html' );
        _write_page( $page, '<html></html>' ) or die 'cannot stage the page';
        my $err = File::Spec->catfile( $dir, 'driver.err' );
        my ( $out, $status, $timed_out ) = _run_render( $fake_node, $RENDER_DRIVER, $page, $err, 5 );
        ok( !$timed_out && !defined $status,
            'a node that cannot be launched reports a staging failure, not an exception' );
        my $err_text = '';
        if ( open my $efh, '<', $err ) { local $/; $err_text = <$efh> // ''; }
        ok( length $err_text, 'the launch error is carried into the render diagnostic' );
    }
};

subtest 'declaration position never outranks a later rule' => sub {
    my $fillers = join ' ', map { "--filler-$_: 0;" } 1 .. 1001;
    my $staged = $html;
    my $done = $staged =~ s/(<\/style>)/.editor-rail { $fillers background: #1f2f42; }\n.editor-rail { background: #000000; }\n$1/;
    ok( $done, 'the long declaration list is staged' );
    my ($diffs) = _conformance_differences($staged);
    ok( ( grep { /^left_rail: rail background.*'#000000'/ } @$diffs ),
        'the later rule wins however long the earlier rule is' );
};

subtest 'the STASH overlay border is judged per edge' => sub {
    my $edged = $rendered_html;
    $edged =~ s/(<\/style>)/.editor-overlay { border-top: 2px solid red; }\n$1/;
    my ($edged_diffs) = _conformance_differences( $html, $edged );
    ok( ( grep { /^centre_column: block STASH \(present\) field border/ } @$edged_diffs ),
        'a visible border on one overlay edge is named' );
    my $colour_only = $rendered_html;
    $colour_only =~ s/(<\/style>)/.editor-overlay { border: red; }\n$1/;
    my ($colour_diffs) = _conformance_differences( $html, $colour_only );
    ok( !( grep { /^centre_column: block STASH \(present\) field border/ } @$colour_diffs ),
        'a border colour with no style draws nothing and is not named' );
};

subtest 'grid placement longhands, signed order and non-participating children' => sub {
    my $longhand = $html;
    $longhand =~ s/(<\/style>)/.editor-guide { grid-column-start: 1; }\n$1/;
    my ($lh_diffs) = _conformance_differences($longhand);
    ok( ( grep { /^layout: grid placement/ } @$lh_diffs ),
        'a grid placement longhand is named as unresolved' );
    my $signed = $html;
    $signed =~ s/(<\/style>)/.editor-rail { order: +1; }\n$1/;
    my ($signed_diffs) = _conformance_differences($signed);
    ok( ( grep { /^left_rail: grid column/ } @$signed_diffs ),
        'an order written with a leading plus is honoured' );
    my $hidden = $html;
    my $done = $hidden =~ s/(<div class="editor-workspace">)/$1<div style="display: none"><\/div>/;
    ok( $done, 'the hidden child is staged' );
    my ($hidden_diffs) = _conformance_differences($hidden);
    ok( !( grep { /grid column/ } @$hidden_diffs ),
        'a display: none child occupies no grid column' );
};

subtest 'border components resolve in cascade order, and hidden placement is silent' => sub {
    my $reset = $rendered_html;
    $reset =~ s/(<\/style>)/.editor-overlay { border-top: 2px solid red; border: 0; }\n$1/;
    my ($reset_diffs) = _conformance_differences( $html, $reset );
    ok( !( grep { /^centre_column: block STASH \(present\) field border/ } @$reset_diffs ),
        'a later border shorthand resets an earlier visible edge' );
    my $drawn = $rendered_html;
    $drawn =~ s/(<\/style>)/.editor-overlay { border: 0; border-top: 2px solid red; }\n$1/;
    my ($drawn_diffs) = _conformance_differences( $html, $drawn );
    ok( ( grep { /^centre_column: block STASH \(present\) field border/ } @$drawn_diffs ),
        'a later visible edge over a reset border is named' );

    my $probe = $html;
    $probe =~ s/(<\/style>)/.probe-child { grid-column-start: 1; }\n$1/;
    $probe =~ s/(<div class="editor-workspace">)/$1<div class="probe-child" style="display: none"><\/div>/;
    my ($probe_diffs) = _conformance_differences($probe);
    ok( !( grep { /^layout: grid placement/ } @$probe_diffs ),
        'a placement longhand on a non-participating child is not named' );
};

subtest 'a required region with no participating grid item is named' => sub {
    my $hidden = $html;
    $hidden =~ s/(<\/style>)/.editor-guide { display: none; }\n$1/;
    my ($diffs) = _conformance_differences($hidden);
    ok( ( grep { /^right_guidance_panel: grid column.*no participating grid item/ } @$diffs ),
        'the hidden guidance panel is named as holding no grid item' );
};

subtest 'border none keeps its width, and inline borders enter the edge cascade' => sub {
    my $drawn = $rendered_html;
    $drawn =~ s/(<\/style>)/.editor-overlay { border: none; border-style: solid; }\n$1/;
    my ($drawn_diffs) = _conformance_differences( $html, $drawn );
    ok( ( grep { /^centre_column: block STASH \(present\) field border/ } @$drawn_diffs ),
        'a solid style over border: none draws at the initial width and is named' );
    my $zero = $rendered_html;
    $zero =~ s/(<\/style>)/.editor-overlay { border: 0; border-style: solid; }\n$1/;
    my ($zero_diffs) = _conformance_differences( $html, $zero );
    ok( !( grep { /^centre_column: block STASH \(present\) field border/ } @$zero_diffs ),
        'a solid style over border: 0 stays invisible and is not named' );

    my $inline_node = { tag => 'div', children => [],
        attrs => { class => 'editor-overlay', style => 'border: 2px solid red' } };
    is( _visible_border_edge($inline_node), 'border-top: 2px solid',
        'an inline border shorthand resolves into the edge cascade' );
    my $zero_node = { tag => 'div', children => [],
        attrs => { class => 'editor-overlay', style => 'border: 0.0px solid red' } };
    is( _visible_border_edge($zero_node), undef,
        'a solid style at a zero width in any unit names no visible edge' );
    my $zero_em = { tag => 'div', children => [],
        attrs => { class => 'editor-overlay', style => 'border-style: solid; border-width: 0em' } };
    is( _visible_border_edge($zero_em), undef,
        'a solid style with a separate zero width names no visible edge' );
};

subtest 'text runs and display: contents stand as the browser lays them out' => sub {
    my $textual = $html;
    my $done = $textual =~ s/(<div class="editor-workspace">)/$1Status\n/;
    ok( $done, 'the text run is staged' );
    my ($text_diffs) = _conformance_differences($textual);
    ok( ( grep { /^left_rail: grid column/ } @$text_diffs ),
        'a non-whitespace text run takes the first grid column as an anonymous item' );

    my $wrapped = $html;
    $wrapped =~ s/(<div class="editor-workspace">)/$1<div style="display: contents"><\/div>/;
    my ($wrapped_diffs) = _conformance_differences($wrapped);
    ok( !( grep { /grid column/ } @$wrapped_diffs ),
        'an empty display: contents wrapper takes no grid column' );
    my $filled = $html;
    $filled =~ s/(<div class="editor-workspace">)/$1<div style="display: contents"><span><\/span><\/div>/;
    my ($filled_diffs) = _conformance_differences($filled);
    ok( ( grep { /^left_rail: grid column/ } @$filled_diffs ),
        'the child of a display: contents wrapper takes the column in its place' );

    my $split = $html;
    $split =~ s/(<div class="editor-workspace">)/$1Status<!-- note --> update\n/;
    my ($split_diffs) = _conformance_differences($split);
    ok( ( grep { /^left_rail: grid column.*'column 2'/ } @$split_diffs ),
        'text split only by a comment is one anonymous item, not two' );
};

subtest 'negated selectors, resolved card borders and list typography are honoured' => sub {
    my $negated = $html;
    $negated =~ s/(<\/style>)/.editor-rail:not(.editor-rail) { background: #000000; }\n$1/;
    my ($neg_diffs) = _conformance_differences($negated);
    ok( !( grep { /^left_rail: rail background/ } @$neg_diffs ),
        'a rule negated off the rail never applies to it' );

    my $edgeless = $html;
    $edgeless =~ s/(<\/style>)/.editor-block-missing { border-top-style: none; }\n$1/;
    my ($edge_diffs) = _conformance_differences($edgeless);
    ok( ( grep { /\(missing\) card border/ } @$edge_diffs ),
        'a missing card edge removed by a longhand is named' );

    my $listed = $html;
    $listed =~ s/(<\/style>)/.editor-guide li { color: red; }\n$1/;
    my ($list_diffs) = _conformance_differences($listed);
    ok( ( grep { /^right_guidance_panel: list item color/ } @$list_diffs ),
        'the guidance list item colour is judged against the design' );
};

subtest 'a zero-valued border requirement is still checked' => sub {
    my $bordered = $html;
    $bordered =~ s/(<\/style>)/.editor-topbar-actions button { border: 2px solid red; }\n$1/;
    my ($diffs) = _conformance_differences($bordered);
    ok( ( grep { /^top_bar: .*border/ } @$diffs ),
        'a border drawn where the design requires none is named' );
    my $styled = $html;
    $styled =~ s/(<\/style>)/.editor-topbar-actions button { border-style: solid; }\n$1/;
    my ($styled_diffs) = _conformance_differences($styled);
    ok( !( grep { /^top_bar: .*border/ } @$styled_diffs ),
        'a visible style at zero width draws nothing and is not named' );
    my $calc = $html;
    $calc =~ s/(<\/style>)/.editor-topbar-actions button { border-style: solid; border-width: calc(2px); }\n$1/;
    my ($calc_diffs) = _conformance_differences($calc);
    ok( ( grep { /^top_bar: .*border/ } @$calc_diffs ),
        'an unresolved width expression is not read as zero' );
    my $bare_node = { tag => 'button', children => [], text => '',
        attrs => { style => 'border-style: solid' } };
    my @saved = @DIFFERENCES;
    @DIFFERENCES = ();
    _check_border_edge( 'top_bar', $bare_node, 'button border-top',
        { width => '0', style => 'none', color => undef } );
    ok( scalar @DIFFERENCES == 1,
        'a visible style with no width declared is drawn at the initial width' );
    @DIFFERENCES = @saved;
};

subtest 'the fresh STASH value and the visible region order are judged' => sub {
    my $filled = $rendered_html;
    my $done = $filled =~ s/(<textarea[^>]*>)STASH:\s*(<\/textarea>)/${1}STASH: sample$2/;
    ok( $done, 'the rendered STASH value is staged non-empty' );
    my ($filled_diffs) = _conformance_differences( $html, $filled );
    ok( ( grep { /^centre_column: block STASH \(present\) field value/ } @$filled_diffs ),
        'a non-empty fresh STASH body is named even with the empty presentation standing' );

    # The order pair judges the workspace crossing the
    # strip: the strip is the order-0 sibling the workspace
    # at order 1 passes, and levelling to 0 restores the
    # design order against it. Since issue 473 the shipped
    # page carries no strip, so both pages carry it by
    # staging (the FF2 pattern); the judgement is the
    # page's own order machinery, under the loaded
    # specification.
    my $wrong = _page_with_note_strip($html);
    $wrong =~ s/(<\/style>)/.editor-workspace { order: 1; }\n$1/;
    my ($wrong_diffs) = _conformance_differences($wrong);
    ok( ( grep { /^page: visible region order/ } @$wrong_diffs ),
        'a staged wrong visible order is named' );
    my $levelled = _page_with_note_strip($html);
    $levelled =~ s/(<\/style>)/.editor-workspace { order: 0; }\n$1/;
    my ($levelled_diffs) = _conformance_differences($levelled);
    ok( !( grep { /^page: visible region order/ } @$levelled_diffs ),
        'with the flex order levelled, the visible order is the design order' );
};

subtest 'the region order check fires on a staged out-of-order page' => sub {
    # Stage the inversion at the checker's boundary: the real
    # regions of the served page, with the recorded document
    # positions of the left rail and the right guidance panel
    # exchanged, so the page the checker judges carries those two
    # regions out of order.
    my ( undef, $region ) = _conformance_differences($html);
    my %staged   = %$region;
    my %position = %{ $region->{position} };
    my ( $rail_node, $panel_node ) = @staged{qw(left_rail right_guidance_panel)};
    @position{ $rail_node, $panel_node } = @position{ $panel_node, $rail_node };
    $staged{position} = \%position;
    @DIFFERENCES = ();
    _check_page( \%staged, $spec );
    my @order_differences = grep { /^page: region order - / } @DIFFERENCES;
    is( scalar(@order_differences), 1,
        'the order check names the staged region inversion' )
      or diag explain \@DIFFERENCES;
};

subtest 'quoting, attribute selectors, signed widths and the hidden strip' => sub {
    # The strip specimens judge the cascade machinery against
    # the fixture region (issue 473): the shipped
    # specification no longer carries the region, so their
    # pages carry the strip by staging and their runs swap
    # the carrying specification in, restoring it after.
    my $strip_page = _page_with_note_strip($html);
    my $sq = $strip_page;
    $sq =~ s/(<section class="editor-note">)/<section class="editor-note" style='font-size: 25px'>/;
    my $at = $strip_page;
    $at =~ s/(<\/style>)/.editor-note h2 { font-size: 16px; }\n.editor-note h2[data-density] { font-size: 15px; }\n$1/;
    my $hn = $strip_page;
    $hn =~ s/(<\/style>)/.editor-note { display: none; }\n$1/;
    my $loaded_spec = $spec;
    $spec = _spec_with_note_strip();
    # Each run is judged before the next is made: the
    # checker returns its file-scope differences list, so a
    # later run overwrites an earlier run's list.
    my ($sq_d) = _conformance_differences($sq);
    ok( ( grep { /^note_strip: note strip font-size/ } @$sq_d ),
        'a single-quoted inline style reaches the cascade' );
    my ($at_d) = _conformance_differences($at);
    ok( ( grep { /^note_strip: note heading font-size/ } @$at_d ),
        'a rule whose attribute condition the element fails does not win' );
    my ($hn_d) = _conformance_differences($hn);
    $spec = $loaded_spec;
    ok( ( grep { /^note_strip:/ } @$hn_d ),
        'a note strip that generates no box is reported' );
    my $sz = $html;
    $sz =~ s/(<\/style>)/.editor-topbar-actions button { border-style: solid; border-width: +0px; }\n$1/;
    my ($sz_d) = _conformance_differences($sz);
    ok( !( grep { /^top_bar: .*border/ } @$sz_d ),
        'a signed zero width is zero' );
    my $uc = $html;
    $uc =~ s/(<\/style>)/.editor-block-missing { border-width: calc(2px); }\n$1/;
    my ($uc_d) = _conformance_differences($uc);
    ok( ( grep { /^centre_column: .*border/ } @$uc_d ),
        'an unresolved width on a required border is named, not passed over' );
    my $cr = $html;
    $cr =~ s/(<\/style>)/main { flex-direction: column-reverse; }\n$1/;
    my ($cr_d) = _conformance_differences($cr);
    ok( ( grep { /^page: visible region order/ } @$cr_d ),
        'a reversed flex direction inverts the visible order and is named' );
};

subtest 'the responsive judgement resolves the cascade at the width' => sub {
    my $imp = $html;
    $imp =~ s/(\.editor-workspace \{[^}]*grid-template-columns: 240px minmax\(0, 1fr\) 270px;)/$1/;
    $imp =~ s/(<\/style>)/.editor-workspace { display: grid !important; grid-template-columns: 240px minmax(0, 1fr) 270px !important; }\n$1/;
    my ($imp_d) = _conformance_differences($imp);
    ok( ( grep { /^layout: responsive rule/ } @$imp_d ),
        'an important desktop declaration wins at the breakpoint and is named' );
    my $mw = $html;
    $mw =~ s/(<\/style>)/\@media (max-width: 950px) { .editor-workspace { display: grid; grid-template-columns: 240px minmax(0, 1fr) 270px; } }\n$1/;
    my ($mw_d) = _conformance_differences($mw);
    ok( ( grep { /^layout: responsive rule/ } @$mw_d ),
        'a media rule applying at the width joins the cascade' );
};

subtest 'the rendered centre answers for present cards, identified under its own rules' => sub {
    my $emptied = $rendered_html;
    $emptied =~ s/<style[^>]*>.*?<\/style>/<style><\/style>/s;
    my ($em_d) = _conformance_differences( $html, $emptied );
    ok( ( grep { /^centre_column: block TITLE \(present\)/ } @$em_d ),
        'an emptied rendered stylesheet does not fall back to the served rules' );
    my ( undef, $region ) = _conformance_differences($html);
    my $inline_grid = $rendered_html;
    $inline_grid =~ s/<style[^>]*>.*?<\/style>/<style><\/style>/s;
    $inline_grid =~ s/(<div class="editor-workspace">)/<div class="editor-workspace" style="display: grid; grid-template-columns: 240px minmax(0, 1fr) 270px;">/;
    my ($ig_d) = _conformance_differences( $html, $inline_grid );
    ok( ( grep { /^centre_column: block TITLE \(present\) card background/ } @$ig_d ),
        'with the rendered centre identified by its inline grid, the emptied sheet reaches the card comparison' );
    my $served = $html;
    my $card = '<div class="editor-block"><div class="editor-block-label">'
      . '<span class="editor-block-name">TITLE</span>'
      . '<span class="editor-block-state">Present</span></div>'
      . '<input class="editor-title-input" value="Served Title"></div>';
    $served =~ s/(<div class="editor-blocks" id="instruction-blocks">)/$1$card/;
    my ( undef, $sregion ) = _conformance_differences($served);
    @DIFFERENCES = ();
    _check_centre_column( $sregion, $spec->{regions}, undef, 1 );
    ok( ( grep { /^centre_column: block TITLE \(present\) - / } @DIFFERENCES ),
        'with no rendered centre identified, the served card does not answer' );
    my $renamed = '<html><head><style>'
      . '.renamed-grid { display: grid; grid-template-columns: 240px minmax(0, 1fr) 270px; }'
      . '</style></head><body><main><div class="renamed-grid">'
      . '<nav class="editor-rail"></nav>'
      . '<form id="instruction-form"><h1>Edit a page</h1><div class="editor-blocks" id="instruction-blocks"></div></form>'
      . '<aside class="editor-guide"></aside></div></main></body></html>';
    my $rregion = _identify_regions_from_html($renamed);
    ok( $rregion && $rregion->{centre_column},
        'the rendered centre is identified under the rendered rules' );
    ok( $rregion->{layout}
          && ( $rregion->{layout}{attrs}{class} // '' ) =~ /renamed-grid/,
        'the layout is the renamed grid itself, not a fallback find' );
};

subtest 'media chains, alternatives and the responsive range' => sub {
    my $nest = $html;
    $nest =~ s/(<\/style>)/\@media (min-width: 950px) { \@media (max-width: 950px) { .editor-workspace { display: grid; grid-template-columns: 240px minmax(0, 1fr) 270px; } } }\n$1/;
    my ($nest_d) = _conformance_differences($nest);
    ok( !( grep { /^layout: responsive rule at .*keeps more than one track/ } @$nest_d ),
        'a nested rule whose outer condition excludes the width stays out' );
    my $nest_in = $html;
    $nest_in =~ s/(<\/style>)/\@media (max-width: 950px) { \@media (max-width: 950px) { .editor-workspace { display: grid; grid-template-columns: 240px minmax(0, 1fr) 270px; } } }\n$1/;
    my ($nest_in_d) = _conformance_differences($nest_in);
    ok( ( grep { /^layout: responsive rule at .*keeps more than one track/ } @$nest_in_d ),
        'the same nested payload under a chain that admits the width is named' );
    ok( !_media_applies_at( "(min-width: 950px)\n\@\@\n(max-width: 950px)", 900 ),
        'the chain itself excludes the judged width on its outer link' );
    ok( _media_applies_at( "(min-width: 950px)\n\@\@\n(max-width: 950px)", 950 ),
        'the chain applies where both links hold, so the exclusion is the outer link at work' );
    my $alt = $html;
    $alt =~ s/(<\/style>)/\@media print, (max-width: 950px) { .editor-workspace { display: grid; grid-template-columns: 240px minmax(0, 1fr) 270px; } }\n$1/;
    my ($alt_d) = _conformance_differences($alt);
    ok( ( grep { /^layout: responsive/ } @$alt_d ),
        'a media list applies when any alternative applies' );
    my $low = $html;
    $low =~ s/(<\/style>)/\@media (max-width: 800px) { .editor-workspace { display: grid; grid-template-columns: 240px minmax(0, 1fr) 270px; } }\n$1/;
    my ($low_d) = _conformance_differences($low);
    ok( ( grep { /^layout: responsive/ } @$low_d ),
        'a narrower rule restoring three columns below the breakpoint is named' );
    my $blk = $html;
    $blk =~ s/(<\/style>)/\@media (max-width: 900px) { .editor-workspace { display: block; } }\n$1/;
    my ($blk_d) = _conformance_differences($blk);
    ok( ( grep { /^layout: responsive/ } @$blk_d ),
        'the workspace must keep its stacking form at the breakpoint' );
    my $hide = $html;
    $hide =~ s/(<\/style>)/\@media (max-width: 900px) { .editor-workspace > form { display: none; } }\n$1/;
    my ($hide_d) = _conformance_differences($hide);
    ok( ( grep { /^centre_column: responsive/ } @$hide_d ),
        'the centre column participates in the responsive stack' );
};

subtest 'attribute names, values and body attributes' => sub {
    # Every specimen in this subtest works on the strip's
    # heading, so the whole subtest judges against the
    # fixture region (issue 473): its pages carry the strip
    # by staging and its runs swap the carrying
    # specification in, restoring it after.
    my $strip_page = _page_with_note_strip($html);
    my $dg = $strip_page;
    $dg =~ s/(<h2>Note)/<h2 data-density2="x">Note/;
    $dg =~ s/(<\/style>)/.editor-note h2[data-density] { font-size: 15px; }\n.editor-note h2 { font-size: 16px; }\n$1/;
    my $sp = $strip_page;
    $sp =~ s/(<h2>Note)/<h2 data-density="wide mode">Note/;
    $sp =~ s/(<\/style>)/.editor-note h2[data-density="wide mode"] { font-size: 16px; }\n$1/;
    my $op = $strip_page;
    $op =~ s/(<h2>Note)/<h2 data-density="wide">Note/;
    $op =~ s/(<\/style>)/.editor-note h2[data-density^="zz"] { font-size: 16px; }\n$1/;
    my $bd = $strip_page;
    $bd =~ s/<body>/<body data-density="wide">/;
    $bd =~ s/(<\/style>)/body[data-density] .editor-note h2 { font-size: 16px; }\n$1/;
    my $spec_case = $strip_page;
    $spec_case =~ s/(<h2>Note)/<h2 class="red" data-tone="hot.red">Note/;
    $spec_case =~ s/(<\/style>)/.editor-note h2[data-tone="hot.red"] { font-size: 15px; }\n.editor-note h2[data-tone] { font-size: 16px; }\n$1/;
    my $loaded_spec = $spec;
    $spec = _spec_with_note_strip();
    # Judged run by run, as in the quoting subtest: a later
    # run overwrites an earlier run's differences list.
    my ($dg_d) = _conformance_differences($dg);
    ok( ( grep { /^note_strip: note heading font-size/ } @$dg_d ),
        'an attribute name is read whole, digits included' );
    my ($sp_d) = _conformance_differences($sp);
    ok( ( grep { /^note_strip: note heading font-size/ } @$sp_d ),
        'a quoted attribute value with a space matches as one condition' );
    my ($op_d) = _conformance_differences($op);
    ok( !( grep { /^note_strip: note heading font-size/ } @$op_d ),
        'a prefix attribute condition is evaluated, not passed over' );
    my ($bd_d) = _conformance_differences($bd);
    ok( ( grep { /^note_strip: note heading font-size/ } @$bd_d ),
        'the body carries its attributes to the matcher' );
    my ($spec_d) = _conformance_differences($spec_case);
    $spec = $loaded_spec;
    ok( ( grep { /^note_strip: note heading font-size/ } @$spec_d ),
        'specificity counts tokens, not punctuation inside values' );
};

subtest 'signed shorthand widths, contents strips and flex shapes' => sub {
    my $sw = $html;
    $sw =~ s/(<\/style>)/.editor-topbar-actions button { border: +0px solid red; }\n$1/;
    my ($sw_d) = _conformance_differences($sw);
    ok( !( grep { /^top_bar: .*border/ } @$sw_d ),
        'a signed zero in the border shorthand is zero' );
    my $ct = _page_with_note_strip($html);
    $ct =~ s/(<\/style>)/.editor-note { display: contents; }\n$1/;
    my $loaded_spec_ct = $spec;
    $spec = _spec_with_note_strip();
    my ($ct_d) = _conformance_differences($ct);
    $spec = $loaded_spec_ct;
    ok( ( grep { /^note_strip:/ } @$ct_d ),
        'a contents strip generates no box and is reported' );
    my $ff = $html;
    $ff =~ s/(<\/style>)/main { flex-flow: column-reverse; }\n$1/;
    my ($ff_d) = _conformance_differences($ff);
    ok( ( grep { /^page: visible region order/ } @$ff_d ),
        'the flex-flow shorthand resolves into the visible order' );
    my $row = $html;
    $row =~ s/(<\/style>)/main { flex-direction: row; }\n$1/;
    my ($row_d) = _conformance_differences($row);
    ok( ( grep { /^page: visible region order/ } @$row_d ),
        'a horizontal row is not a vertical order' );
    my $one = $rendered_html;
    $one =~ s/(\.editor-workspace \{[^}]*grid-template-columns: )240px minmax\(0, 1fr\) 270px/${1}minmax(0, 1fr)/;
    my ($one_d) = _conformance_differences( $html, $one );
    ok( !( grep { /^centre_column: block (?:TITLE|STASH) \(present\) - design says 'a block card/ } @$one_d ),
        'a one-track rendered workspace still identifies its cards' );
};

subtest 'quoted commas and tag ends, shorthand cascades and responsive intervals are honoured' => sub {
    # CC1: a comma inside a quoted attribute value does not
    # split the selector list. (Fixture region, issue 473:
    # CC1 and CC2 judge the strip, so their pages carry it
    # by staging and their runs swap the carrying
    # specification in.)
    my $cc1 = _page_with_note_strip($html);
    $cc1 =~ s/(<\/style>)/.editor-note h2[data-tone="a,b"] { font-size: 16px; }\n$1/;
    # CC2: a > inside a quoted attribute does not end the tag;
    # the inline style after it still reads.
    my $cc2 = _page_with_note_strip($html);
    my $cc2_done = $cc2 =~ s/(<section class="editor-note")/${1} data-label="A > B" style="font-size: 25px"/;
    ok( $cc2_done, 'the quoted tag end case is staged' );
    my $loaded_spec_cc = $spec;
    $spec = _spec_with_note_strip();
    my ($cc1_diffs) = _conformance_differences($cc1);
    ok( !( grep { /^note_strip: note heading/ } @$cc1_diffs ),
        'a quoted comma does not split a selector list' );
    my ($cc2_diffs) = _conformance_differences($cc2);
    $spec = $loaded_spec_cc;
    ok( ( grep { /^note_strip: note strip font-size/ } @$cc2_diffs ),
        'a tag end inside a quoted attribute does not lose the tag' );

    # CC3: the font shorthand enters the cascade as its
    # longhands.
    my $cc3 = $rendered_html;
    $cc3 =~ s/(<\/style>)/.editor-overlay { font: 24px\/2 Arial, sans-serif; }\n$1/;
    my ($cc3_diffs) = _conformance_differences( $html, $cc3 );
    ok( ( grep { /block STASH.*font-size.*24px/ } @$cc3_diffs ),
        'a font shorthand is judged as its longhands' );

    # CC4: flex-flow tokens are read by type, and an omitted
    # direction falls to the row initial the shorthand resets
    # to.
    my $cc4 = $html;
    my $cc4_done = $cc4 =~ s/flex-direction: column;/flex-flow: nowrap;/;
    ok( $cc4_done, 'the flex-flow reset case is staged' );
    my ($cc4_diffs) = _conformance_differences($cc4);
    ok( ( grep { /^page: visible region order.*side by side/ } @$cc4_diffs ),
        'flex-flow without a direction token resets the direction to row' );
    my $cc4b = $html;
    $cc4b =~ s/flex-direction: column;/flex-flow: wrap column-reverse;/;
    my ($cc4b_diffs) = _conformance_differences($cc4b);
    ok( ( grep { /^page: visible region order/ } @$cc4b_diffs ),
        'a wrap-first flex-flow still reads its direction token' );

    # CC5: the intervals between breakpoints are judged, not
    # only the boundaries.
    my $cc5 = $html;
    my $cc5_done = $cc5 =~ s/\@media \(max-width: 900px\)/\@media (max-width: 600px)/;
    ok( $cc5_done, 'the interval case is staged' );
    $cc5 =~ s/(<\/style>)/\@media (min-width: 800px) and (max-width: 900px) { .editor-workspace { grid-template-columns: minmax(0, 1fr); } }\n$1/;
    my ($cc5_diffs) = _conformance_differences($cc5);
    ok( ( grep { /responsive rule at 700px/ } @$cc5_diffs ),
        'an interval between breakpoints is judged at its interior' );

    # CC6: grid placement is judged in the responsive cascade.
    my $cc6 = $html;
    $cc6 =~ s/(<\/style>)/\@media (max-width: 900px) { .editor-workspace { display: grid; grid-template-columns: minmax(0, 1fr); } .editor-workspace > form { grid-column: 2; } }\n$1/;
    my ($cc6_diffs) = _conformance_differences($cc6);
    ok( ( grep { /responsive placement at 900px/ } @$cc6_diffs ),
        'a placement override in the responsive cascade is named' );

    # CC7: a field surface that generates no box is named.
    my $cc7 = $rendered_html;
    $cc7 =~ s/(<\/style>)/.editor-title-input { display: none; }\n$1/;
    my ($cc7_diffs) = _conformance_differences( $html, $cc7 );
    ok( ( grep { /block TITLE.*field.*no box/ } @$cc7_diffs ),
        'a hidden TITLE field surface is named' );
    my $cc7b = $rendered_html;
    $cc7b =~ s/(<\/style>)/.editor-overlay { display: none; }\n$1/;
    my ($cc7b_diffs) = _conformance_differences( $html, $cc7b );
    ok( ( grep { /block STASH.*field.*no box/ } @$cc7b_diffs ),
        'a hidden STASH field surface is named' );

    # CC8: an undeclared flex direction is the row initial.
    my $cc8 = $html;
    my $cc8_done = $cc8 =~ s/ display: flex; flex-direction: column;/ display: flex;/;
    ok( $cc8_done, 'the undeclared direction case is staged' );
    my ($cc8_diffs) = _conformance_differences($cc8);
    ok( ( grep { /^page: visible region order.*side by side/ } @$cc8_diffs ),
        'an undeclared flex direction lays the regions side by side' );
};

subtest 'comments, spaced slashes, family-less fonts and the flex scope are honoured' => sub {
    # DD3: a comment's apostrophe does not stop the parse.
    # (Fixture region, issue 473: the specimen judges the
    # strip, so its page carries it by staging and its run
    # swaps the carrying specification in.)
    my $dd3 = _page_with_note_strip($html);
    $dd3 =~ s/(<section class="editor-note">)/<!-- author's note -->$1/;
    my $loaded_spec_dd = $spec;
    $spec = _spec_with_note_strip();
    my ($dd3_diffs) = _conformance_differences($dd3);
    $spec = $loaded_spec_dd;
    ok( !( grep { /^note_strip: the note strip/ } @$dd3_diffs ),
        'an HTML comment does not stop the parse' );

    # DD4: the spaced font slash still carries its line-height.
    my $dd4 = $rendered_html;
    $dd4 =~ s/(<\/style>)/.editor-overlay { font: 13px \/ 3 Menlo, Consolas, monospace; }\n$1/;
    my ($dd4_diffs) = _conformance_differences( $html, $dd4 );
    ok( ( grep { /block STASH.*line-height/ } @$dd4_diffs ),
        'a spaced font slash carries its line-height' );

    # DD5: a family-less font shorthand is dropped whole.
    my $dd5 = $rendered_html;
    $dd5 =~ s/(<\/style>)/.editor-overlay { font: 24px\/2; }\n$1/;
    my ($dd5_diffs) = _conformance_differences( $html, $dd5 );
    ok( !( grep { /block STASH.*font-size/ } @$dd5_diffs ),
        'a font shorthand without its family changes nothing' );

    # DD6: the row initial applies only to a flex container.
    my $dd6 = $html;
    my $dd6_done = $dd6 =~ s/ display: flex; flex-direction: column;//;
    ok( $dd6_done, 'the block-flow case is staged' );
    my ($dd6_diffs) = _conformance_differences($dd6);
    ok( !( grep { /^page: visible region order/ } @$dd6_diffs ),
        'block flow stacks the regions whatever the direction default' );
};

subtest 'invalid fonts fall before duplicates, and grid containers order their items' => sub {
    # EE1: the valid font survives the invalid one after it.
    my $ee1 = $rendered_html;
    $ee1 =~ s/(<\/style>)/.editor-overlay { font: 24px\/2 Arial; font: 13px\/2; }\n$1/;
    my ($ee1_diffs) = _conformance_differences( $html, $ee1 );
    ok( ( grep { /block STASH.*font-size.*24px/ } @$ee1_diffs ),
        'an invalid font declaration does not discard the valid one before it' );

    # EE2: a grid container sequences by order-modified order.
    # (Fixture page, issue 473, as the order pair above: the
    # workspace at order 1 crosses the strip at order 0, so
    # the page carries the strip by staging.)
    my $ee2 = _page_with_note_strip($html);
    $ee2 =~ s/(<\/style>)/main { display: grid; grid-template-columns: 1fr; } .editor-workspace { order: 1; }\n$1/;
    my ($ee2_diffs) = _conformance_differences($ee2);
    ok( ( grep { /^page: visible region order/ } @$ee2_diffs ),
        'a grid container reorders its items by their order values' );
};

subtest 'CSS-wide fonts resolve, and explicit grid rows place their items' => sub {
    # FF1: font: inherit is a valid declaration and resolves
    # through the ancestors. (Fixture region, issue 473:
    # the specimen rewrites the strip's own rule, so its
    # page carries the strip entire by staging and its run
    # swaps the carrying specification in.)
    my $ff1 = _page_with_note_strip($html);
    my $ff1_done = $ff1 =~ s/\.editor-note h2 \{[^}]*\}/.editor-note h2 { font: 15px Arial; font: inherit; }/;
    ok( $ff1_done, 'the CSS-wide font case is staged' );
    my $loaded_spec_ff = $spec;
    $spec = _spec_with_note_strip();
    my ($ff1_diffs) = _conformance_differences($ff1);
    $spec = $loaded_spec_ff;
    ok( ( grep { /^note_strip: note heading font-size/ } @$ff1_diffs ),
        'a CSS-wide font resolves to the inherited value' );

    # FF2: definite grid rows place their items; order governs
    # only the auto-placed remainder. (Its page carries the
    # strip element by staging, as the third placed item;
    # the judgement is the page's own order machinery, under
    # the loaded specification.)
    my $ff2 = _page_with_note_strip($html);
    $ff2 =~ s/(<\/style>)/main { display: grid; grid-template-columns: 1fr; } .editor-topbar { grid-row: 1; } .editor-workspace { grid-row: 2; order: 1; } .editor-note { grid-row: 3; }\n$1/;
    my ($ff2_diffs) = _conformance_differences($ff2);
    ok( !( grep { /^page: visible region order/ } @$ff2_diffs ),
        'explicitly placed grid items stand in their rows' );
};

subtest 'unset follows inheritance, and placed rows run past the item count' => sub {
    # GG1: unset on a non-inherited property resets it.
    # (Fixture region, issue 473, as FF1.)
    my $gg1 = _page_with_note_strip($html);
    $gg1 =~ s/(<\/style>)/main { border-top-style: solid; } .editor-note { border-top-style: unset; }\n$1/;
    my $loaded_spec_gg = $spec;
    $spec = _spec_with_note_strip();
    my ($gg1_diffs) = _conformance_differences($gg1);
    $spec = $loaded_spec_gg;
    ok( ( grep { /^note_strip:/ } @$gg1_diffs ),
        'unset on a non-inherited property does not inherit' );

    # GG2: a region placed beyond the item count still stands.
    # (Fixture page, as FF2.)
    my $gg2 = _page_with_note_strip($html);
    $gg2 =~ s/(<\/style>)/main { display: grid; grid-template-columns: 1fr; } .editor-topbar { grid-row: 1; } .editor-workspace { grid-row: 3; } .editor-note { grid-row: 5; }\n$1/;
    my ($gg2_diffs) = _conformance_differences($gg2);
    ok( !( grep { /^page: visible region order/ } @$gg2_diffs ),
        'placed regions beyond the item count keep their rows' );
};

subtest 'initial border colours compare, and far rows cost no walk' => sub {
    # HH4: an unset border colour resolves to currentcolor and
    # is compared, not skipped. (Fixture region, issue 473,
    # as FF1.)
    my $hh4 = _page_with_note_strip($html);
    $hh4 =~ s/(<\/style>)/main { border-top-color: red; } .editor-note { border-top-color: unset; }\n$1/;
    my $loaded_spec_hh = $spec;
    $spec = _spec_with_note_strip();
    my ($hh4_diffs) = _conformance_differences($hh4);
    $spec = $loaded_spec_hh;
    ok( ( grep { /^note_strip:.*border/ } @$hh4_diffs ),
        'an unset border colour is compared as currentcolor' );

    # HH5: a region placed at a far row is sequenced without
    # walking every row up to it. (Fixture page, as FF2.)
    my $hh5 = _page_with_note_strip($html);
    $hh5 =~ s/(<\/style>)/main { display: grid; grid-template-columns: 1fr; } .editor-topbar { grid-row: 1; } .editor-workspace { grid-row: 3; } .editor-note { grid-row: 1000000000; }\n$1/;
    my $started = time();
    my ($hh5_diffs) = _conformance_differences($hh5);
    ok( !( grep { /^page: visible region order/ } @$hh5_diffs ) && time() - $started < 30,
        'a far placed row is sequenced without a row-by-row walk' );
};

subtest 'a border colour resolving through currentcolor compares resolved' => sub {
    # Issue 421: on the color property, currentcolor means
    # inheritance - the note's colour resolves to main's, and
    # the unset border colour (initial currentcolor) compares
    # as that resolved colour, not as the literal keyword.
    # (Fixture region, issue 473: both specimens judge the
    # strip, so their pages carry it by staging and their
    # runs swap the carrying specification in.)
    my $cc = _page_with_note_strip($html);
    $cc =~ s/(<\/style>)/main { color: #c9a227; } .editor-note { color: currentcolor; border-top-color: unset; }\n$1/;
    # The control: the inherited colour differs from the
    # design, and the difference is named with the resolved
    # colour.
    my $cc2 = _page_with_note_strip($html);
    $cc2 =~ s/(<\/style>)/main { color: #111111; } .editor-note { color: currentcolor; border-top-color: unset; }\n$1/;
    my $loaded_spec_ccx = $spec;
    $spec = _spec_with_note_strip();
    my ($cc_diffs) = _conformance_differences($cc);
    ok( !( grep { /^note_strip:.*border/ } @$cc_diffs ),
        'a currentcolor resolution matching the design names no difference' );
    my ($cc2_diffs) = _conformance_differences($cc2);
    $spec = $loaded_spec_ccx;
    ok( ( grep { /^note_strip:.*border.*#111111/ } @$cc2_diffs ),
        'a currentcolor resolution away from the design is named resolved' );
};

# Issue 431 pin: the render driver's wait must be sized by
# the build's own progress, not a flat eight seconds. Under
# the instrumented gate the page build runs several times
# slower, and a card that builds at twelve seconds is a
# built card; the standing driver reports it as never built.
# This page builds its only card twelve seconds in, through
# the real driver, and the render is required to succeed.
{
    my $node = _find_node();
    SKIP: {
        skip 'node is not available for the late-build render pin', 2 if !$node;
        my $late_page = q{<!DOCTYPE html>
<html><head><title>late build</title></head><body>
<div id="instruction-blocks"><div class="editor-block editor-block-missing">placeholder</div></div>
<script>
setTimeout(function () {
  var container = document.getElementById('instruction-blocks');
  var card = document.createElement('div');
  card.className = 'editor-block';
  card.id = 'late-block';
  card.textContent = 'built late';
  container.replaceChildren(card);
}, 12000);
</script>
</body></html>
};
        my $dir       = tempdir( CLEANUP => 1 );
        my $page_file = File::Spec->catfile( $dir, 'late-page.html' );
        ok( _write_page( $page_file, $late_page ), 'the late-build page is written' );
        my $modules = _node_path();
        local $ENV{NODE_PATH} = $modules if $modules;
        my $err_file = File::Spec->catfile( $dir, 'late-driver.err' );
        my ( $out, $status, $timed_out )
            = _run_render( $node, $RENDER_DRIVER, $page_file, $err_file );
        ok( !$timed_out && defined $status && $status == 0 && defined $out
              && index( $out, 'id="late-block"' ) >= 0
              && index( $out, 'editor-block-missing' ) < 0,
            'a card that builds at twelve seconds renders, rather than reading as never built' );
    }
}

# Issue 431, review 6347178488: the driver's deadline and
# the caller's deadline must be coordinated from the spawn,
# not from the end of the driver's startup. A jsdom load
# slowed by six seconds - a shim module first on NODE_PATH
# that waits before delegating to the real jsdom - must not
# push the driver's own timeout past the caller's bound: a
# page that never builds is required to end in the driver's
# exit 3, observed by the caller, not in a caller kill. The
# shim leaves a load marker before its wait, and the pin
# judges the marker beside the exit: a jsdom installed in
# an ancestor node_modules resolves before NODE_PATH
# (review 6347640487), so without the marker the delay
# could silently never run and the exit would prove
# nothing.
{
    my $node    = _find_node();
    my $modules = _node_path();
    SKIP: {
        skip 'node or the jsdom staging is not available for the deadline pin', 2
            if !$node || !$modules;
        my $real_jsdom = File::Spec->catdir( $modules, 'jsdom' );
        skip 'the real jsdom module is not staged for the deadline pin', 2
            if !-d $real_jsdom;
        my $dir       = tempdir( CLEANUP => 1 );
        my $shim_root = File::Spec->catdir( $dir, 'shim' );
        my $shim_mod  = File::Spec->catdir( $shim_root, 'jsdom' );
        mkdir $shim_root or die "cannot stage the shim root: $!";
        mkdir $shim_mod  or die "cannot stage the shim module: $!";
        _write_page( File::Spec->catfile( $shim_mod, 'package.json' ),
            '{"name":"jsdom","main":"index.js"}' )
            or die 'cannot stage the shim package';
        my $marker = File::Spec->catfile( $dir, 'shim-loaded' );
        my $shim_js = "var marker = process.env.DD431_SHIM_MARKER;\n"
            . "if (marker) { require('fs').writeFileSync(marker, 'shim-loaded\\n'); }\n"
            . "var start = Date.now();\n"
            . "while (Date.now() - start < 6000) {}\n"
            . 'module.exports = require('
            . JSON::XS->new->encode($real_jsdom) . ");\n";
        _write_page( File::Spec->catfile( $shim_mod, 'index.js' ), $shim_js )
            or die 'cannot stage the shim module script';
        my $page_file = File::Spec->catfile( $dir, 'never-page.html' );
        _write_page( $page_file, q{<!DOCTYPE html>
<html><head><title>never build</title></head><body>
<div id="instruction-blocks"><div class="editor-block editor-block-missing">placeholder</div></div>
</body></html>
} ) or die 'cannot stage the never-built page';
        my $sep = $^O eq 'MSWin32' ? ';' : ':';
        local $ENV{NODE_PATH} = $shim_root . $sep . $modules;
        local $ENV{DD431_SHIM_MARKER} = $marker;
        my $err_file = File::Spec->catfile( $dir, 'deadline-driver.err' );
        my ( $out, $status, $timed_out )
            = _run_render( $node, $RENDER_DRIVER, $page_file, $err_file );
        ok( -e $marker, 'the delay shim loaded for the deadline pin' );
        ok( !$timed_out && defined $status && $status == ( 3 << 8 ),
            'a never-built page ends in the driver exit 3 even when the jsdom load takes six seconds' );
    }
}


subtest 'review pins: the flex message anchoring and the unresolved border colour' => sub {
    # Q on PR 460: the message branch /^flex|inline-flex$/
    # reads as (^flex) or (inline-flex$), so a display that
    # merely starts or ends with the word is described as a
    # flex workspace. The verdict is eq-guarded; the named
    # text is the defect.
    my $fx = $html;
    $fx =~ s/(<\/style>)/\@media (max-width: 900px) { .editor-workspace { display: flexible; flex-direction: column; } }\n$1/;
    my ($fx_diffs) = _conformance_differences($fx);
    ok( ( grep { /^layout: responsive/ } @$fx_diffs ),
        'flex pin premise: a non-stacking phone form names a layout difference' );
    ok( !( grep { /^layout: responsive.*the flex workspace does not stack/ } @$fx_diffs ),
        'flex pin: a display merely starting with flex is not described as a flex workspace' );
    ok( ( grep { /^layout: responsive.*neither a one-track grid nor a flex column/ } @$fx_diffs ),
        'flex pin: the difference names the neither form' );
    my $fx2 = $html;
    $fx2 =~ s/(<\/style>)/\@media (max-width: 900px) { .editor-workspace { display: -webkit-inline-flex; flex-direction: column; } }\n$1/;
    my ($fx2_diffs) = _conformance_differences($fx2);
    ok( !( grep { /^layout: responsive.*the flex workspace does not stack/ } @$fx2_diffs ),
        'flex pin: a display merely ending with inline-flex is not described as a flex workspace' );

    # CodeRabbit on PR 460: a border colour declared as
    # currentcolor whose colour resolves to no value (the
    # colour stands at initial, on the element or up the
    # walk) is skipped by the defined guard - the required
    # comparison must be named unresolved instead.
    # (Fixture region, issue 473: both unresolved specimens
    # judge the strip, so their pages carry it by staging
    # and their runs swap the carrying specification in.)
    my $uc = _page_with_note_strip($html);
    $uc =~ s/(<\/style>)/.editor-note { color: initial; border-top-color: currentcolor; }\n$1/;
    my $uc2 = _page_with_note_strip($html);
    $uc2 =~ s/(<\/style>)/main { color: initial; } .editor-note { color: inherit; border-top-color: currentcolor; }\n$1/;
    my $loaded_spec_uc = $spec;
    $spec = _spec_with_note_strip();
    my ($uc_diffs) = _conformance_differences($uc);
    ok( ( grep { /^note_strip:.*border.*unresolved/ } @$uc_diffs ),
        'unresolved pin: a currentcolor border on an initial colour is named unresolved, not skipped' );
    my ($uc2_diffs) = _conformance_differences($uc2);
    $spec = $loaded_spec_uc;
    ok( ( grep { /^note_strip:.*border.*unresolved/ } @$uc2_diffs ),
        'unresolved pin: the walk reaching an initial colour is named unresolved too' );
    # The walk arm stages color: inherit on the note because
    # the page colours the note itself (#435468 in its own
    # rule): without it the note's colour never climbs, and
    # the arm would judge the note's own colour instead of
    # the walk - the staging fault this pin set's first
    # staging carried, caught on the debug run's own output.
};


subtest 'review pins round 2: wrapping and out-of-flow regions in the phone stack' => sub {
    # CodeRabbit Minor, review 6362759874: a flex column
    # that wraps is not a single column. The staged shape is
    # the review's own: wrap on, a fixed height and children
    # sized so the regions require separate flex lines.
    my $wr = $html;
    $wr =~ s/(<\/style>)/\@media (max-width: 900px) { .editor-workspace { display: flex; flex-direction: column; flex-wrap: wrap; height: 200px; min-height: 0; } .editor-workspace > * { flex: 0 0 150px; min-height: 150px; } }\n$1/;
    my ($wr_diffs) = _conformance_differences($wr);
    ok( ( grep { /^layout: responsive.*wrap/ } @$wr_diffs ),
        'wrap pin: a wrapping flex column names a layout difference for the wrap' );
    # The same through the flex-flow shorthand.
    my $wf = $html;
    $wf =~ s/(<\/style>)/\@media (max-width: 900px) { .editor-workspace { display: flex; flex-flow: column wrap; height: 200px; min-height: 0; } .editor-workspace > * { flex: 0 0 150px; min-height: 150px; } }\n$1/;
    my ($wf_diffs) = _conformance_differences($wf);
    ok( ( grep { /^layout: responsive.*wrap/ } @$wf_diffs ),
        'wrap pin: flex-flow column wrap names the wrap too' );

    # CodeRabbit Minor, outside the diff in the same review:
    # a required region taken out of flow (position fixed or
    # absolute) leaves the stack, but the region guard read
    # only display: none.
    my $fx = $html;
    $fx =~ s/(<\/style>)/\@media (max-width: 900px) { .editor-workspace > form { position: fixed; inset: 0; } }\n$1/;
    my ($fx_diffs) = _conformance_differences($fx);
    ok( ( grep { /^centre_column: responsive.*out of flow/ } @$fx_diffs ),
        'flow pin: a fixed centre column is named out of flow' );
    my $ab = $html;
    $ab =~ s/(<\/style>)/\@media (max-width: 900px) { .editor-workspace > nav { position: absolute; } }\n$1/;
    my ($ab_diffs) = _conformance_differences($ab);
    ok( ( grep { /^left_rail: responsive.*out of flow/ } @$ab_diffs ),
        'flow pin: an absolute left rail is named out of flow' );
};


subtest 'review pins round 3: the CSS-wide flex-wrap values stand at nowrap' => sub {
    # CodeRabbit Minor, round 3 on PR 460: flex-wrap is not
    # an inherited property, so initial and unset both stand
    # at its initial value, nowrap. The round 2 predicate
    # compared the raw cascade value, so a non-wrapping
    # column declared with either keyword was rejected and
    # named as wrapping.
    for my $keyword (qw(initial unset nowrap)) {
        my $kw = $html;
        $kw =~ s/(<\/style>)/\@media (max-width: 900px) { .editor-workspace { display: flex; flex-direction: column; flex-wrap: $keyword; } }\n$1/;
        my ($kw_diffs) = _conformance_differences($kw);
        ok( !( grep { /^layout: responsive/ } @$kw_diffs ),
            "wrap keyword pin: flex-wrap $keyword names no layout difference" );
    }
};


subtest 'review pins round 4: explicit inherit resolves from the parent' => sub {
    # CodeRabbit Minor, round 4 on PR 460: _resolved cuts
    # its walk at a non-inherited property even when the
    # value there is an explicit inherit, so a wrap
    # propagated by inherit from body through main never
    # reaches the flex-wrap check, which then accepts the
    # wrapping column at the substituted nowrap.
    my $inh = $html;
    $inh =~ s/(<\/style>)/\@media (max-width: 900px) { body { flex-wrap: wrap; } main { flex-wrap: inherit; } .editor-workspace { display: flex; flex-direction: column; flex-wrap: inherit; height: 200px; min-height: 0; } .editor-workspace > * { flex: 0 0 150px; min-height: 150px; } }\n$1/;
    my ($inh_diffs) = _conformance_differences($inh);
    ok( ( grep { /^layout: responsive.*wrap/ } @$inh_diffs ),
        'inherit pin: a wrap propagated by explicit inherit names the wrapping difference' );
    # Controls: an inherit chain that resolves to nowrap,
    # and one that resolves to no declaration at all, both
    # keep the column accepted.
    my $ctl = $html;
    $ctl =~ s/(<\/style>)/\@media (max-width: 900px) { body { flex-wrap: nowrap; } main { flex-wrap: inherit; } .editor-workspace { display: flex; flex-direction: column; flex-wrap: inherit; } }\n$1/;
    my ($ctl_diffs) = _conformance_differences($ctl);
    ok( !( grep { /^layout: responsive/ } @$ctl_diffs ),
        'inherit control: an inherit chain resolving to nowrap names no layout difference' );
    my $ctl2 = $html;
    $ctl2 =~ s/(<\/style>)/\@media (max-width: 900px) { main { flex-wrap: inherit; } .editor-workspace { display: flex; flex-direction: column; flex-wrap: inherit; } }\n$1/;
    my ($ctl2_diffs) = _conformance_differences($ctl2);
    ok( !( grep { /^layout: responsive/ } @$ctl2_diffs ),
        'inherit control: an inherit chain reaching no declaration names no layout difference' );
};

done_testing();





__END__

=head1 NAME

t/1124-design-conformance-editor-workspace.t - the issue 349 design
conformance harness for the Editor Workspace

=head1 PURPOSE

Judge the built Editor Workspace page against the checkable
properties of its agreed design, so a drift between the design
and the product fails a test instead of being found by eye.

=head1 WHY IT EXISTS

The checks that stood before this harness pinned fragments: the
restyle test (t/1107) asserts the mock's colour values appear
somewhere in the page code, and the eyeball verdict was a one-off
human judgement with no artefact and no repeat. A page could pass
every fragment pin and still not look like the mock - values
present but applied to the wrong element, or the layout
rearranged. Issue 349 commissions the instrument that closes
that gap: the whole design, judged on the elements themselves.

=head1 WHEN TO USE

Run it whenever the Editor Workspace page, its inline styling or
the conformance specification changes. It stands in the suite as
the conformance gate for the page: a change that drifts the page
from the agreed design fails here, and a design that is
re-agreed changes the specification first, never the checks to
fit the page.

=head1 HOW TO USE

The file is a self-contained test. It loads the specification
from design/issue349/spec-issue349-editor-workspace.json (skipping
cleanly where that file is absent, as in an installed tarball),
serves the fresh editor page on a fixture home, identifies the
five regions by role, resolves each element's styling from the
page's own inline stylesheet through a small cascade, and records
every difference between the design and the page. The conformance
test passes when no difference is unaccounted: a difference a
ruling has decided stands is encoded in the file as a named
ruled exception (today one: the Play control in the top bar,
ruled on issue 349's record) and is reported as accounted,
with its ruling. Unaccounted differences are printed as
diagnostics, so a failing run is the differences report. The
closing subtests pin the checker's judgements: staged drifts
on the served and rendered pages (the rail background, the
cascade precedence family, the top bar under its count
difference, the present blocks' head and field, the panel and
note strip counts, the card order, the region order) must
each be named by the checker.

=head1 WHAT USES IT

Nothing in the product uses it; it is a test-suite instrument.
The workflow around it: a difference that is a product gap goes
to the developer through Ryan against these checks as the pins;
a value that is wrong in the specification is corrected in the
specification by the designer through Ryan (as the rail tag
texts were, to the 303 state words, in the specification's
republication at 4515d344). Faye double-checks the harness as
the tester's counterpart. The eyeball step keeps its place
beside it and leaves its comparison as a filed artefact.

=head1 EXAMPLES

A difference line, as the first run printed them:

  top_bar: buttons - design says '1 (Save page)', page has '2 (Play, Save page)'

Differences are grouped by region - page, layout, top_bar,
left_rail, centre_column, right_guidance_panel - and
name the property, the design's value and the page's value, or
state that the page has nothing where the design specifies a
piece.

=head1 SEE ALSO

t/1106 (the workspace's behaviour), t/1107 (the restyle fragment
pins, kept standing as its own pins), design/issue349 (the
specification in its markdown and JSON forms, Ada's, published
on branch design/issue349-conformance-spec).

=cut
