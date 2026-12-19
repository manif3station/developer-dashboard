use strict;
use warnings;

# Issue 687: ICON is listed missing but the editor gives no way
# to add it (Ada pass 34, after design 0ab1a36c on the issue).
# Missing ICON gets the HEAD treatment in the rail only:
# editor-rail-add, ddAddSection('ICON'), purpose "An icon for
# the page - click to add it, Tab never creates it". No centre
# card (the mock stands HEAD's card alone), no Tab change, no
# favicon change, bookmark files meta.codes/meta.head/meta.icon
# untouched. Counts and actions, not presence: the served
# entry's own onclick is run in node against the served
# ddAddSection/insert/compose code and ICON blocks are counted,
# so a dead entry can never pass. The DOM around those functions
# is stubbed in the real blocks' shape (no data-section on
# present blocks, placeholders only, stripped TITLE input); real
# DOM wiring stands in t/1191 and rendered desktop/phone at
# least 99 percent is Ada's eyeball at the final head, not
# faked here. Helper tier uses this same editor renderer; the
# helper leg is eyeball/proof, named, not claimed.
# Empty ICON on save: PageDocument re-emits only non-empty, so
# an empty block drops on save and the purpose line promises
# only adding it, never that an empty one persists.

use Cwd qw(getcwd);
use File::Spec ();
use File::Temp qw(tempdir);
use IPC::Open3 ();
use Symbol qw(gensym);
use JSON::PP ();
use Test::More;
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
use Developer::Dashboard::Platform qw(command_in_path_direct);
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

my $APP = 'Developer::Dashboard::Web::App';
my $PURPOSE = 'An icon for the page - click to add it, Tab never creates it';

BAIL_OUT('DD_REQUIRE_NODE is set and node is not in PATH: the click cells cannot run, and their skip is not a pass')
  if $ENV{DD_REQUIRE_NODE} && !command_in_path_direct('node');

sub states {
    my (%over) = @_;
    my %s = map { $_ => 'present' } qw(TITLE ICON HEAD BOOKMARK NOTE STASH HTML CODE1);
    $s{$_} = $over{$_} for keys %over;
    return \%s;
}
sub rail  { $APP->can('_editor_rail_html')->( $_[0], undef, {} ) }
sub guide { $APP->can('_editor_guide_html')->( $_[0] ) }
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

# --- AC1/AC2 rail: missing, present, empty; HEAD unchanged ---
{
    my $r = rail( states( ICON => 'missing', HEAD => 'missing' ) );
    my $i = by_name( $r, 'ICON' );
    is( $i->{state}, 'missing', 'ICON missing: state stands' );
    is( $i->{purpose}, $PURPOSE, 'ICON missing: Ada click wording exact' );
    like( $i->{class} // '', qr/\beditor-rail-add\b/, 'ICON missing: add affordance class' );
    like( $i->{attrs} // '', qr/onclick="ddAddSection\('ICON'\); return false;"/,
        'ICON missing: click adds ICON' );
    my $h = by_name( $r, 'HEAD' );
    like( $h->{attrs} // '', qr/ddAddSection\('HEAD'\)/, 'control: HEAD click unchanged' );
    is( $h->{purpose}, 'Browser and search settings - click to add it, Tab never creates it',
        'control: HEAD wording unchanged' );
    my @click = map { $_->{name} } grep { $_->{attrs} =~ /onclick/ } entries($r);
    is_deeply( \@click, [qw(ICON HEAD)], 'exactly ICON and HEAD clickable, nothing else widened' );
    my @names = map { $_->{name} } entries($r);
    is_deeply( [ @names[ 0 .. 2 ] ], [qw(TITLE ICON HEAD)], 'rail emit order unchanged' );

    for my $st ( 'present', 'present and empty' ) {
        my $e = by_name( rail( states( ICON => $st ) ), 'ICON' );
        is( $e->{attrs}, '', "ICON $st: no add entry, no duplicate door" );
        unlike( $e->{class} // '', qr/editor-rail-add/, "ICON $st: no affordance class" );
    }
    # ICON alone missing: still the one clickable entry.
    my $only = rail( states( ICON => 'missing' ) );
    is_deeply( [ map { $_->{name} } grep { $_->{attrs} =~ /onclick/ } entries($only) ],
        ['ICON'], 'ICON alone missing: the one clickable entry' );
}

# --- AC3 guide: Tab list true, HEAD alert, no ICON centre card ---
{
    my $s = states( ICON => 'missing', HEAD => 'missing' );
    my $g = guide($s);
    my ($tab) = $g =~ /editor-guide-tab">(.*?)<\/ol>/s;
    is_deeply( [ $tab =~ /<li>([^<]+)<\/li>/g ],
        [ 'TITLE', 'BOOKMARK', 'NOTE', 'STASH', 'HTML', 'CODE1', 'CODE2, then CODE3 upward' ],
        'How Tab works unchanged: no ICON, no HEAD' );
    like( $g, qr/HEAD is easy to miss/, 'control: HEAD alert stands' );
    like( $g, qr/ICON and HEAD are not created yet/, 'guide still names both missing' );
    my $cards = $APP->can('_editor_addables_html')->($s);
    ok( index( $cards, 'data-section="HEAD"' ) >= 0, 'control: HEAD centre card stands' );
    ok( index( $cards, 'data-section="ICON"' ) < 0, 'Ada mock: no ICON centre card' );
}

# --- AC4 round trip and empty behaviour, as it stands ---
{
    my $sep = ':' . ( '-' x 80 ) . ':';
    my $doc = Developer::Dashboard::PageDocument->from_instruction(
        "TITLE: T\n$sep\nICON: star-icon\n$sep\nHEAD: <title>x</title>\n$sep\nHTML: <p>[% icon %]</p>\n" );
    is( $doc->{meta}{icon}, 'star-icon', 'typed ICON parses to meta icon' );
    my $out = $doc->canonical_instruction;
    my @order = $out =~ /^([A-Z]+\d*):/mg;
    is_deeply( [ grep { /^(TITLE|ICON|HEAD|HTML)$/ } @order ], [qw(TITLE ICON HEAD HTML)],
        'typed ICON re-emits in emit order' );
    # Ryan ruling 19 Dec: meta.icon is the one disk truth, no
    # top-level as_hash/canonical_json shape change; the render
    # outcome is judged on the served page below.
    my $cj = JSON::PP->new->decode( $doc->canonical_json );
    is( $cj->{meta}{icon}, 'star-icon', 'canonical_json keeps meta.icon' );
    ok( !exists $cj->{icon}, 'canonical_json gains no top-level icon key' );
    my $empty = Developer::Dashboard::PageDocument->from_instruction(
        "TITLE: T\n$sep\nICON:\n$sep\nHTML: <p>x</p>\n" );
    unlike( $empty->canonical_instruction, qr/^ICON:/m,
        'empty ICON drops on save, pinned as it stands' );
    unlike( $PURPOSE, qr/sav|keep|stay/i, 'wording promises no empty persistence' );
}

# --- Served editor: fresh, existing, with ICON; click counts ---
my $home = tempdir( CLEANUP => 1 );
my ( $fresh, $existing_html );
{
    local $ENV{HOME} = $home;
    delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
    delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
    delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
    my $cwd = getcwd();
    chdir $home or die "chdir $home: $!";
    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $store = Developer::Dashboard::PageStore->new( paths => $paths );
    my $app   = Developer::Dashboard::Web::App->new(
        auth     => Developer::Dashboard::Auth->new( files => $files, paths => $paths ),
        config   => Developer::Dashboard::Config->new( files => $files, paths => $paths ),
        pages    => $store,
        sessions => Developer::Dashboard::SessionStore->new( paths => $paths ) );
    my $get = sub {
        my $res = $app->handle( path => $_[0], remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } );
        my $html = $res->[2];
        if ( ref $html eq 'HASH' && ref $html->{stream} eq 'CODE' ) {
            my $o = ''; $html->{stream}->( sub { $o .= $_[0] if defined $_[0] } ); $html = $o;
        }
        return ( $res->[0], $html // '' );
    };
    my ( $st, $html ) = $get->('/');
    $fresh = $html;
    is( $st, 200, 'fresh editor serves' );
    my $i = by_name( $html, 'ICON' );
    is( $i->{purpose}, $PURPOSE, 'fresh served: Ada wording' );
    like( $i->{attrs} // '', qr/ddAddSection\('ICON'\)/, 'fresh served: ICON clickable' );

    $store->save_page( Developer::Dashboard::PageDocument->new(
        id => 'noiconpage', title => 'Workspace Page', description => 'A note body',
        layout => { body => '<p>body</p>' }, state => { project => 'demo' },
        meta => { codes => [ { id => 'CODE1', body => 'print 1' } ] } ) );
    $store->save_page( Developer::Dashboard::PageDocument->new(
        id => 'iconpage', title => 'Icon Page', description => 'n',
        layout => { body => '<p>ICONVAL:[% icon %]</p>' }, state => {},
        meta => { icon => 'star-icon', codes => [] } ) );
    my ( $s1, $h1 ) = $get->('/app/noiconpage/edit');
    $existing_html = $h1;
    is( $s1, 200, 'existing editor serves' );
    like( by_name( $h1, 'ICON' )->{attrs} // '', qr/ddAddSection\('ICON'\)/,
        'existing without ICON: clickable add' );
    my ( $s2, $h2 ) = $get->('/app/iconpage/edit');
    is( by_name( $h2, 'ICON' )->{attrs}, '', 'existing with ICON: no add entry' );
    ok( index( $h2, 'star-icon' ) >= 0, 'existing with ICON: value reloads in editor' );
    my ( $s3, $h3 ) = $get->('/app/iconpage');
    ok( index( $h3, 'ICONVAL:star-icon' ) >= 0, 'render: template receives icon exactly' )
      or diag "render status $s3: " . substr( $h3, 0, 400 );
    unlike( $h3, qr/<link\b[^>]*star-icon/, 'saved icon invents no favicon link' );
    $store->save_page( Developer::Dashboard::PageDocument->new(
        id => 'noiconrender', title => 'N', description => 'n',
        layout => { body => '<p>ICONVAL:[% icon %]:END</p>' }, state => {},
        meta => { codes => [] } ) );
    my @warn;
    my ( $s4, $h4 ) = do { local $SIG{__WARN__} = sub { push @warn, $_[0] }; $get->('/app/noiconrender') };
    ok( $s4 == 200 && index( $h4, 'ICONVAL::END' ) >= 0 && !@warn,
        'absent ICON renders empty, no error or warning' )
      or diag "status $s4 warnings @warn";
    chdir $cwd or die "chdir back: $!";
}

# --- Click and count in node, served code and served onclick ---
SKIP: {
    skip 'node is not available on this machine', 16 if !command_in_path_direct('node');
    my ($onclick) = ( by_name( $existing_html, 'ICON' )->{attrs} // '' ) =~ /onclick="([^"]*)"/;
    my ($head_onclick) = ( by_name( $existing_html, 'HEAD' )->{attrs} // '' ) =~ /onclick="([^"]*)"/;
    my $extract = sub {
        my ($name) = @_;
        my $pos = index( $existing_html, "function $name(" );
        die "served script lacks $name" if $pos < 0;
        my $rest = substr( $existing_html, $pos );
        my ( $depth, $seen ) = ( 0, 0 );
        for my $n ( 0 .. length($rest) - 1 ) {
            my $c = substr( $rest, $n, 1 );
            if    ( $c eq '{' ) { $depth++; $seen = 1 }
            elsif ( $c eq '}' ) { $depth--; return substr( $rest, 0, $n + 1 ) if $seen && !$depth }
        }
        die "unbalanced $name";
    };
    # Dynamic closure, never a fixed list: every dd* function
    # declaration the seeds call, and theirs in turn, is extracted
    # from the served script, so a new helper in ddAddSection runs
    # here instead of ReferenceErroring. Only the DOM-building and
    # layout leaves are stubbed below, in the real blocks' shape.
    my %stubbed = map { $_ => 1 } qw(ddCreateEditorBlock ddSyncBlock);
    my %taken; my @queue = qw(ddAddSection ddNextDirectiveForContext ddBlockText ddBlockLabel);
    my @code;
    while ( my $name = shift @queue ) {
        next if $taken{$name}++ || $stubbed{$name};
        next if index( $existing_html, "function $name(" ) < 0;
        my $body = $extract->($name);
        push @code, $body;
        push @queue, $body =~ /\b(dd[A-Z]\w*)\s*\(/g;
    }
    my $code = join "\n", @code;
    my ($sep) = $existing_html =~ /ddLegacySep = '([^']+)'/;
    my $driver = <<'JS';
const spec = JSON.parse(require('fs').readFileSync(process.argv[3], 'utf8'));
let ddNavigating = false, focused = null;
const ddLegacySep = spec.sep;
const ddSource = { value: '' };
// Real shape (ddCreateEditorBlock / _editor_addables_html): a
// present block carries NO data-section - only missing
// placeholders do - identity stands in its text and label span,
// and a single-line TITLE is a stripped title input. A guard
// reading data-section off present blocks therefore fails here
// exactly as it would never fire in the browser.
function makeBlock(text) {
  const directive = ddDirectiveName(String(text).split('\n')[0] || '');
  const nameSpan = { textContent: ddBlockLabel(text, 0) };
  const stateSpan = { textContent: '' };
  let editor = null, titleInput = null;
  if (directive === 'TITLE') { titleInput = { value: ddBlockBody(text) }; }
  else editor = { value: text, focus() { focused = this; }, setSelectionRange() {} };
  const block = { className: 'editor-block', dataset: {},
    classList: { contains: c => c === 'editor-block' },
    getAttribute: () => null,
    querySelector: (sel) => sel === '.instruction-block-editor' ? editor
      : sel === '.editor-title-input' ? titleInput
      : sel === '.editor-block-name' ? nameSpan
      : sel === '.editor-block-state' ? stateSpan : null,
    remove() { ddBlocks.children = ddBlocks.children.filter(c => c !== block); } };
  return block;
}
function makePlaceholder(name) {
  const nameSpan = { textContent: name };
  const block = { className: 'editor-block editor-block-missing', missing: true,
    dataset: { section: name },
    classList: { contains: c => c === 'editor-block' || c === 'editor-block-missing' },
    getAttribute: (a) => a === 'data-section' ? name : null,
    querySelector: (sel) => sel === '.editor-block-name' ? nameSpan : null,
    remove() { ddBlocks.children = ddBlocks.children.filter(c => c !== block); } };
  return block;
}
const ddBlocks = { children: [],
  querySelectorAll(sel) { return sel.includes(':not(.editor-block-missing)') ? this.children.filter(c => !c.missing)
    : sel.includes('editor-block-missing') ? this.children.filter(c => c.missing) : this.children.slice(); },
  querySelector(sel) { const m = sel.match(/data-section="([^"]+)"/);
    return m ? (this.children.find(c => c.getAttribute('data-section') === m[1]) || null) : null; },
  insertBefore(b, ref) { this.children.splice(this.children.indexOf(ref), 0, b); },
  appendChild(b) { this.children.push(b); } };
function ddCreateEditorBlock(text) { return makeBlock(text); }
function ddSyncBlock() {}
JS
    $driver .= $code . <<'JS';

function stage(names) {
  ddBlocks.children = names.map(n => n[0] === '!' ? makePlaceholder(n.slice(1)) : makeBlock(n + ': x'));
  ddSource.value = ''; focused = null; ddNavigating = false;
}
function click(onclick) { if (!onclick) return false; eval('(function(){' + onclick + '})()'); return true; }
const blockName = c => ddDirectiveName(ddBlockText(c).split('\n')[0] || '');
const count = n => ddBlocks.children.filter(c => !c.missing && blockName(c) === n).length;
const order = () => ddBlocks.children.filter(c => !c.missing).map(blockName);
const out = {};
stage(['TITLE','HEAD','HTML']);
out.clicked = click(spec.onclick);
out.once = { count: count('ICON'), order: order(), focused: focused ? ddDirectiveName(focused.value.split('\n')[0]) : null, source: ddSource.value };
click(spec.onclick);
out.twice = count('ICON'); out.twice_source = ddSource.value;
stage(['TITLE','HTML']);
click(spec.onclick);
out.nohead = order();
stage(['TITLE','HTML']); ddNavigating = true;
click(spec.onclick);
out.navigating = count('ICON');
stage(['TITLE','!HEAD','HTML']);
click(spec.head);
out.head = { count: count('HEAD'), order: order() };
click(spec.head);
out.head_twice = count('HEAD');
stage(['TITLE','HTML','CODE1']);
ddAddSection('CODE2');
out.code2 = { c1: count('CODE1'), c2: count('CODE2') };
// Guard identity must be trimmed the way compose trims: a
// leading blank line or spaces edited in front of ICON/HEAD
// still composes as that section, so the rail click must add
// nothing. Judged on the composed instruction (real
// ddComposeInstruction before and after), never raw first lines.
out.edged = {};
for (const [key, name, prefix, onc] of [
  ['icon_blank','ICON','\n',spec.onclick], ['icon_space','ICON','  ',spec.onclick],
  ['head_blank','HEAD','\n',spec.head], ['head_space','HEAD','  ',spec.head]]) {
  ddBlocks.children = [makeBlock('TITLE: x'), makeBlock(prefix + name + ': x'), makeBlock('HTML: x')];
  ddSource.value = ''; focused = null; ddNavigating = false;
  const before = ddComposeInstruction();
  click(onc);
  out.edged[key] = { before, after: ddComposeInstruction(), blocks: ddBlocks.children.length };
}
out.tab = ['TITLE: x','BOOKMARK: x','NOTE: x','STASH: x','HTML: x','CODE1: x','ICON: x','HEAD: x']
  .map(t => ddNextDirectiveForContext(t, t));
console.log(JSON.stringify(out));
JS
    my $dir = tempdir( CLEANUP => 1 );
    my %f;
    for my $pair ( [ js => $driver ], [ spec => JSON::PP->new->encode(
        { onclick => $onclick, head => $head_onclick, sep => $sep } ) ] ) {
        $f{ $pair->[0] } = File::Spec->catfile( $dir, $pair->[0] );
        open my $fh, '>', $f{ $pair->[0] } or die $!;
        print {$fh} $pair->[1]; close $fh;
    }
    my $err_fh = gensym;
    my $pid = IPC::Open3::open3( my $in, my $out_fh, $err_fh,
        command_in_path_direct('node'), $f{js}, 'x', $f{spec} );
    close $in;
    my $json = do { local $/; <$out_fh> };
    my $err  = do { local $/; <$err_fh> };
    waitpid( $pid, 0 );
    my $r = eval { JSON::PP->new->decode( $json // '' ) } || {};
    diag "node: $err" if !$r->{once};
    is( $r->{once}{count}, 1, 'click: exactly one ICON block' );
    is_deeply( $r->{once}{order}, [qw(TITLE ICON HEAD HTML)],
        'click: ICON between TITLE and HEAD' );
    is( $r->{once}{focused}, 'ICON', 'click: new ICON focused' );
    like( $r->{once}{source} // '', qr/^ICON:$/m, 'click: instruction composed with empty ICON' );
    is( $r->{twice}, 1, 'second click: no duplicate' );
    is_deeply( $r->{nohead}, [qw(TITLE ICON HTML)], 'no HEAD: ICON after TITLE' );
    ok( $onclick && ($r->{navigating} // 1) == 0, 'navigating guard: click adds nothing' );
    is_deeply( $r->{head}{order}, [qw(TITLE HEAD HTML)], 'control: HEAD click unchanged' );
    is( scalar( () = ( $r->{twice_source} // '' ) =~ /^ICON:/mg ), 1,
        'second click: composed instruction carries ICON once' );
    is( $r->{head_twice}, 1, 'HEAD second click: one exact-name guard, no duplicate' );
    is_deeply( $r->{code2}, { c1 => 1, c2 => 1 }, 'exact name only: CODE1 never blocks CODE2' );
    for my $case ( [ icon_blank => 'ICON', 'leading blank line' ],
                   [ icon_space => 'ICON', 'leading spaces' ],
                   [ head_blank => 'HEAD', 'leading blank line' ],
                   [ head_space => 'HEAD', 'leading spaces' ] ) {
        my ( $key, $name, $edge ) = @$case;
        my $e = $r->{edged}{$key} || {};
        my @counts = map { scalar( () = ( $e->{$_} // '' ) =~ /^$name:/mg ) } qw(before after);
        is_deeply( [ @counts, $e->{blocks} ], [ 1, 1, 3 ],
            "$edge $name composes as $name and the click adds no duplicate" )
          or diag "after: " . ( $e->{after} // 'none' );
    }
    is_deeply( $r->{tab},
        [ 'BOOKMARK: ', 'NOTE: ', 'HTML: ', 'HTML: ', 'CODE1: ', 'CODE2: ', '', '' ],
        'Tab code exact next directives, ICON and HEAD never seeded' );
}

done_testing();

__END__

=head1 NAME

t/1225-issue687-icon-rail-add.t - missing ICON is clickable

=head1 PURPOSE

Pins issue 687: missing ICON gets the HEAD rail treatment,
click counts, Tab unchanged, round trip true.

=head1 WHY IT EXISTS

ICON was listed missing with no action anywhere; a presence
pin would let a dead entry pass again.

=head1 WHEN TO USE

Every editor proof, and any change to the rail, guide,
ddAddSection or section order.

=head1 HOW TO USE

prove -Ilib t/1225-issue687-icon-rail-add.t (node for click
cells; DD_REQUIRE_NODE makes its absence fatal).

=head1 WHAT USES IT

The 687 pair, pin attack, hostile read and proof legs.

=head1 EXAMPLES

Missing ICON clicked once gives one focused empty ICON block
between TITLE and HEAD; twice still one.

=cut
