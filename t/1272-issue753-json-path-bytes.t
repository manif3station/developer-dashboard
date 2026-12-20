use strict;
use warnings;

use Encode qw(encode_utf8 decode_utf8);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Test::More;

use Developer::Dashboard::Collector;
use Developer::Dashboard::CollectorRunner;
use Developer::Dashboard::Config;
use Developer::Dashboard::IndicatorStore;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::Housekeeper;
use Developer::Dashboard::JSON qw(json_encode json_decode);
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::RuntimeManager;

# Issue 753: a filesystem path stored in product JSON must round-trip
# byte-identical whatever its encoding. Judged on the bytes the
# filesystem would see, never Perl eq alone (eq greens through
# upgrade, which is how the double-encode hid).

my $base = tempdir( CLEANUP => 1 );
my $home = File::Spec->catdir( $base, 'home' );
make_path($home);
local $ENV{HOME} = $home;
local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = File::Spec->catdir( $base, 'state' );
my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
my $hk    = Developer::Dashboard::Housekeeper->new( paths => $paths );

sub fs_bytes { my ($s) = @_; return !defined $s ? undef : utf8::is_utf8($s) ? encode_utf8($s) : $s }
sub hexs { return unpack 'H*', $_[0] // '' }
sub slurp { my ($f) = @_; open my $fh, '<:raw', $f or die "$f: $!"; local $/; return <$fh> }
sub write_raw { my ( $f, $c ) = @_; open my $fh, '>:raw', $f or die "$f: $!"; print {$fh} $c; close $fh }

# Distinct byte shapes. The UTF-8 cafe and the Latin-1 cafe are
# DIFFERENT directories that a UTF-8-only or Latin-1-only fix
# collapses into one; both stand at once below.
my @shapes = (
    [ 'ascii',        'plain753' ],
    [ 'utf8-cafe',    "caf\xc3\xa9753" ],
    [ 'utf8-chinese', "\xe4\xb8\xad\xe6\x96\x87" . '753' ],
    [ 'latin1',       "caf\xe9753" ],
    [ 'cp1252',       "q\x93\x94753" ],
    [ 'invalid',      "x\xff\xfe\x80753" ],
);

my $seq = 0;
for my $shape (@shapes) {
    my ( $name, $leaf ) = @{$shape};
    my $root = File::Spec->catdir( $base, $leaf, '.developer-dashboard' );
    my $dir  = File::Spec->catdir( $base, 'roots', 'r' . ++$seq );
    $paths->_write_state_metadata( $dir, $root );
    my $meta = $hk->_read_state_metadata($dir);
    is( hexs( fs_bytes( $meta && $meta->{runtime_root} ) ), hexs($root),
        "$name: runtime.json path round-trips byte-identical" );
    is( $meta && $meta->{app_name}, 'developer-dashboard', "$name: text field beside it unchanged" );
}

# Housekeeper: standing non-ASCII runtimes retained past threshold,
# gone still cleaned, active untouched. Directory staging is a
# premise: where the filesystem itself refuses the byte name
# (APFS invalid UTF-8), that cell is a named skip, never a pass;
# the round-trip cells above still judge the encoding there.
sub staged_root {
    my ( $label, $root, %opt ) = @_;
    my $dir = File::Spec->catdir( $paths->state_base_root, '753' . $label );
    make_path($dir);
    write_raw( File::Spec->catfile( $dir, 'keep.txt' ), "keep-$label" );
    if ( $opt{file} ) { write_raw( File::Spec->catfile( $dir, 'runtime.json' ), $opt{file} ); chmod 0600, File::Spec->catfile( $dir, 'runtime.json' ) }
    else { $paths->_write_state_metadata( $dir, $root ) }
    my $old = time - 7200;
    utime $old, $old, $dir;
    return $dir;
}

my %expect;
for my $shape (@shapes) {
    my ( $name, $leaf ) = @{$shape};
    # Latin-1 housekeeper leaf is unique: caf\xe9 mojibake is the
    # UTF-8 cafe, which stands, and retention by naming the wrong
    # directory must not green.
    $leaf = "lat\xe9753" if $name eq 'latin1';
    my $root = File::Spec->catdir( $base, $leaf, '.developer-dashboard' );
    my $made = eval { make_path($root); -d $root };
    if ( !$made ) {
      SKIP: { skip "$name: this filesystem refuses the byte name, housekeeper cell unstageable here", 1 }
        next;
    }
    my $dir = staged_root( "live-$name", $root );
    $expect{$dir} = [ 1, "$name: standing runtime retained byte-identical past threshold" ];
}
my $gone = staged_root( 'gone', File::Spec->catdir( $base, "caf\xc3\xa9-gone753", '.developer-dashboard' ) );
$expect{$gone} = [ 0, 'genuinely gone non-ASCII runtime still cleans normally' ];
my $active = File::Spec->catdir( $paths->state_base_root, '753active' );
make_path($active);
$paths->_write_state_metadata( $active, File::Spec->catdir( $base, 'no-such-753' ) );
$expect{$active} = [ 1, 'young root untouched whatever its metadata says' ];

# C agreement, UTF-8 deciding shape: the C ps1 writer puts the raw
# path bytes in the same pretty envelope. Perl must read the same
# bytes and must not rewrite the file on encoding alone; and the
# Perl-written file must be that same content, so C's exact compare
# also leaves it standing.
sub c_form {
    my ($root) = @_;
    my $esc = $root;
    $esc =~ s/\\/\\\\/g;
    $esc =~ s/"/\\"/g;
    return "{\n   \"app_name\" : \"developer-dashboard\",\n   \"runtime_root\" : \"$esc\"\n}\n";
}
{
    my $root = File::Spec->catdir( $base, "caf\xc3\xa9753", '.developer-dashboard' );
    my $dir  = File::Spec->catdir( $base, 'roots', 'cform' );
    make_path($dir);
    my $file = File::Spec->catfile( $dir, 'runtime.json' );
    write_raw( $file, c_form($root) );
    chmod 0600, $file;
    my $meta = $hk->_read_state_metadata($dir);
    is( hexs( fs_bytes( $meta && $meta->{runtime_root} ) ), hexs($root),
        'C-written runtime.json: Perl reads the same path bytes' );
    my $old = time - 7200;
    utime $old, $old, $file;
    $paths->_write_state_metadata( $dir, $root );
    is( slurp($file), c_form($root), 'Perl does not rewrite the C file on encoding alone (content)' );
    is( ( stat $file )[9], $old, 'Perl does not rewrite the C file on encoding alone (mtime)' );
    my $dir2 = File::Spec->catdir( $base, 'roots', 'perlform' );
    $paths->_write_state_metadata( $dir2, $root );
    is( slurp( File::Spec->catfile( $dir2, 'runtime.json' ) ), c_form($root),
        'Perl-written UTF-8 metadata is byte-identical to the C form, so C leaves it standing' );
}

# Standing double-encoded file (what master Perl writes today):
# repaired or read true, never deleted while the runtime stands.
# Premise: the mojibake twin does NOT stand, so retention cannot
# green by naming the wrong directory.
{
    my $root = File::Spec->catdir( $base, "\xe4\xb8\xad\xe6\x96\x87" . '753', '.developer-dashboard' );
    my $double = json_encode( { runtime_root => $root, app_name => 'developer-dashboard' } );
    my $mojibake = fs_bytes( json_decode($double)->{runtime_root} );
    ok( -d $root && !-e $mojibake, 'premise: true runtime stands, mojibake twin absent' );
    my $dir = staged_root( 'double', $root, file => $double );
    $expect{$dir} = [ 1, 'standing double-encoded runtime.json is not deleted' ];
}
# Unrecoverable-as-JSON metadata (C raw Latin-1 bytes) beside a
# standing runtime: unknown is not gone.
{
    my $root = File::Spec->catdir( $base, "caf\xe9753", '.developer-dashboard' );
    eval { make_path($root) };
    if ( -d $root ) {
        my $dir = staged_root( 'rawlatin', $root, file => c_form($root) );
        $expect{$dir} = [ 1, 'raw non-UTF-8 metadata: unknown is not gone, root retained' ];
    }
    else {
      SKIP: { skip 'raw Latin-1 directory unstageable on this filesystem', 1 }
    }
}

my $result = $hk->run( min_age_seconds => 60 );
ok( $result->{ok}, 'housekeeper run reports success' );
for my $dir ( sort keys %expect ) {
    my ( $want, $label ) = @{ $expect{$dir} };
    if ($want) {
        my $keep = File::Spec->catfile( $dir, 'keep.txt' );
        ok( -d $dir && ( !-f $keep || slurp($keep) =~ /\Akeep-/ ), $label );
    }
    else { ok( !-e $dir, $label ) }
}

# Config path aliases: a stored path field outside runtime.json.
{
    my $cfg = Developer::Dashboard::Config->for_paths($paths);
    for my $shape ( [ 'utf8', "caf\xc3\xa9753" ], [ 'latin1', "caf\xe9753" ], [ 'invalid', "x\xff\xfe\x80753" ] ) {
        my ( $name, $leaf ) = @{$shape};
        my $target = File::Spec->catdir( $base, $leaf, 'target' );
        $cfg->save_global_path_alias( "a753$name", $target );
        my $fresh = Developer::Dashboard::Config->for_paths($paths)->path_aliases;
        my $got = $fresh->{"a753$name"};
        $got = $got->{path} if ref $got eq 'HASH';
        is( hexs( fs_bytes($got) ), hexs($target), "config path alias $name round-trips byte-identical" );
    }
}

# Web state runtime/home path fields.
{
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $rm = bless { files => $files, paths => $paths }, 'Developer::Dashboard::RuntimeManager';
    my $root = File::Spec->catdir( $base, "caf\xc3\xa9753", '.developer-dashboard' );
    $rm->_write_web_state( { pid => 0, runtime => $root, home => File::Spec->catdir( $base, "caf\xe9753" ), note => decode_utf8("caf\xc3\xa9 text") } );
    my $state = $rm->web_state;
    is( hexs( fs_bytes( $state->{runtime} ) ), hexs($root), 'web state runtime path byte-identical' );
    is( hexs( fs_bytes( $state->{home} ) ), hexs( File::Spec->catdir( $base, "caf\xe9753" ) ),
        'web state home Latin-1 path byte-identical' );
    is( $state->{note}, decode_utf8("caf\xc3\xa9 text"), 'Unicode text field in the same record unchanged, no mojibake' );
}

# Text and identity controls.
{
    my $text = decode_utf8("\xe4\xb8\xad\xe6\x96\x87 caf\xc3\xa9");
    is( json_decode( json_encode( { t => $text } ) )->{t}, $text, 'Unicode text still encodes as text' );
    my $root = File::Spec->catdir( $base, "caf\xc3\xa9753", '.developer-dashboard' );
    is( $paths->_state_root_key($root), $paths->_state_root_key($root), 'hashed identity deterministic' );
    isnt( $paths->_state_root_key($root),
        $paths->_state_root_key( File::Spec->catdir( $base, "caf\xe9753", '.developer-dashboard' ) ),
        'UTF-8 cafe and Latin-1 cafe keep distinct state roots' );
}

# Census stores carrying stored filesystem paths (field audit in
# the record): supervisor identity, loop state, collector job,
# project indicator label. Same byte standard, three shapes each;
# a fix applied only to runtime.json/config/web state reds here.
{
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $rm = bless { files => $files, paths => $paths }, 'Developer::Dashboard::RuntimeManager';
    my $collectors = Developer::Dashboard::Collector->new( paths => $paths );
    my $runner = Developer::Dashboard::CollectorRunner->new(
        collectors => $collectors, files => $files, paths => $paths );
    my $indicators = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    for my $shape ( [ 'utf8', "caf\xc3\xa9753" ], [ 'latin1', "caf\xe9753" ], [ 'invalid', "x\xff\xfe\x80753" ] ) {
        my ( $name, $leaf ) = @{$shape};
        my $root = File::Spec->catdir( $base, $leaf, '.developer-dashboard' );
        my $cwd  = File::Spec->catdir( $base, $leaf, 'work' );
        $rm->_write_collector_supervisor_state(
            { pid => 0, status => 'running', runtime => $root, home => $cwd } );
        my $sup = $rm->_collector_supervisor_state;
        is( hexs( fs_bytes( $sup->{runtime} ) ), hexs($root), "supervisor runtime $name byte-identical" );
        is( hexs( fs_bytes( $sup->{home} ) ),    hexs($cwd),  "supervisor home $name byte-identical" );
        $runner->_write_loop_state( "c753$name",
            { pid => 999999, status => 'running', cwd => $cwd, runtime => $root, home => $cwd } );
        my $loop = $runner->loop_state("c753$name");
        is( hexs( fs_bytes( $loop->{cwd} ) ),     hexs($cwd),  "loop cwd $name byte-identical" );
        is( hexs( fs_bytes( $loop->{runtime} ) ), hexs($root), "loop runtime $name byte-identical" );
        is( hexs( fs_bytes( $loop->{home} ) ),    hexs($cwd),  "loop home $name byte-identical" );
        $collectors->write_job( "c753$name", { name => "c753$name", command => 'true', cwd => $cwd } );
        is( hexs( fs_bytes( $collectors->read_job("c753$name")->{cwd} ) ), hexs($cwd),
            "collector job cwd $name byte-identical" );
        $indicators->set_indicator( 'project', label => $cwd, icon => 'P', status => 'ok' );
        is( hexs( fs_bytes( $indicators->get_indicator('project')->{label} ) ), hexs($cwd),
            "project indicator label path $name byte-identical" );
    }
}

done_testing();

__END__

=head1 NAME

t/1272-issue753-json-path-bytes.t - JSON path fields round-trip byte-identical

=head1 PURPOSE

Pins issue 753: non-ASCII filesystem paths stored through the house
JSON encoder double-encoded, so Housekeeper judged a standing
runtime gone and deleted its hashed state root.

=head1 WHY IT EXISTS

Perl eq greens through upgrade, so the defect hid behind equal
strings naming different directories. These cells judge the bytes
the filesystem sees, with the UTF-8 and Latin-1 twins standing at
once so a one-encoding fix collapses and reds.

=head1 WHEN TO USE

Run on any change to the JSON path helper, state metadata,
Housekeeper stale judgement, config aliases or web state.

=head1 HOW TO USE

prove -Ilib t/1272-issue753-json-path-bytes.t

=head1 WHAT USES IT

The branch proof pack for issue 753 and the whole-suite runs.
Windows and Mac legs judge what their filesystems can stage;
named skips are never passes.

=head1 EXAMPLES

A UTF-8 home aged past the stale threshold keeps its state root;
a genuinely gone non-ASCII runtime still cleans; the C-written
runtime.json is neither misread nor rewritten.

=cut
