use strict;
use warnings;

use Encode qw(encode_utf8 decode_utf8);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use Test::More tests => 123;  # fixed plan; red record: master 7a67221382ba 72 defect reds in 104 (753-delta-run.log); hostile cells 105-106 red on ba982a958, signature swaps red there too, cycle/sharing guards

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
my %exact;
for my $d ( keys %expect ) { $exact{$d} = [ slurp( File::Spec->catfile( $d, 'keep.txt' ) ), slurp( File::Spec->catfile( $d, 'runtime.json' ) ) ] if $expect{$d}[0] }
for my $g ( [ 'gone', "caf\xc3\xa9-gone753" ], [ 'gone-latin1', "lat\xe9-gone753" ], [ 'gone-invalid', "x\xff\xfe-gone753" ] ) {
    my $root = File::Spec->catdir( $base, $g->[1], '.developer-dashboard' );
    ok( !-e $root, "premise: $g->[0] runtime truly absent" );
    my $dir = staged_root( $g->[0], $root );
    $expect{$dir} = [ 0, "$g->[0]: genuinely gone runtime still cleans (retain-all-invalid reds)" ];
}
my $active = File::Spec->catdir( $paths->state_base_root, '753active' );
make_path($active);
write_raw( File::Spec->catfile( $active, 'keep.txt' ), 'keep-active' );
ok( !-e File::Spec->catdir( $base, 'no-such-753' ), 'premise: young root names an absent runtime' );
$paths->_write_state_metadata( $active, File::Spec->catdir( $base, 'no-such-753' ) );
$exact{$active} = [ 'keep-active', slurp( File::Spec->catfile( $active, 'runtime.json' ) ) ];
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
    eval { make_path($root) };
    if ( !-d $root ) { SKIP: { skip 'true UTF-8 runtime unstageable on this filesystem', 4 } }
    else {
    # Legacy bytes LITERALLY, independent of the product encoder
    # (after the fix json_encode writes true bytes; a product-staged
    # file would judge a true file with an unsatisfiable premise):
    # master treated each path byte as Latin-1 and UTF-8-encoded it.
    require Encode;
    my $mojibake = Encode::encode_utf8( Encode::decode( 'iso-8859-1', $root ) );
    my $double = c_form($mojibake);
    ok( -d $root, 'premise: true runtime standing' );
    ok( $mojibake ne $root && !-e $mojibake, 'premise: mojibake twin distinct and absent' );
    my $dir = staged_root( 'double', $root, file => $double );
    $exact{$dir} = [ 'keep-double', undef ];  # repair may lawfully rewrite runtime.json
    $expect{$dir} = [ 1, 'standing double-encoded runtime.json is not deleted, keep exact' ];
    my $meta = $hk->_read_state_metadata($dir);
    is( hexs( fs_bytes( $meta && $meta->{runtime_root} ) ), hexs($root),
        'double-encoded metadata read TRUE (repair), not retained-unrepaired forever' );
    $main::double_dir = $dir; $main::double_root = $root;
    }
}
# Unrecoverable-as-JSON metadata (C raw Latin-1 bytes) beside a
# standing runtime: unknown is not gone.
{
    my $root = File::Spec->catdir( $base, "caf\xe9753", '.developer-dashboard' );
    eval { make_path($root) };
    if ( -d $root ) {
        my $dir = staged_root( 'rawlatin', $root, file => c_form($root) );
        $exact{$dir} = [ 'keep-rawlatin', undef ];
        $expect{$dir} = [ 1, 'raw non-UTF-8 metadata: unknown is not gone, root retained, keep exact' ];
        $main::raw_dir = $dir; $main::raw_root = $root;
    }
    else {
      SKIP: { skip 'raw Latin-1 directory unstageable on this filesystem', 1 }
    }
}

my @hk_warnings;
my $result = do { local $SIG{__WARN__} = sub { push @hk_warnings, $_[0] }; $hk->run( min_age_seconds => 60 ) };
# Raw non-UTF-8: read true, or retained LOUDLY (warning or result
# naming it) - silent retention greens nothing.
if ( $main::raw_dir ) {
    my $meta = $hk->_read_state_metadata( $main::raw_dir );
    my $true = $meta && hexs( fs_bytes( $meta->{runtime_root} ) ) eq hexs( $main::raw_root );
    require Data::Dumper;
    my $loud = join( '', @hk_warnings ) . Data::Dumper::Dumper($result);
    my $named = index( $loud, '753rawlatin' ) >= 0 || index( $loud, $main::raw_root ) >= 0;
    ok( $true || ( $named && $loud =~ /unknown|unreadable|retained/i ),
        'raw non-UTF-8 read true, or loud text NAMING the staged root/dir (any warning reds)' );
} else { SKIP: { skip 'raw loud cell: directory unstageable here', 1 } }
ok( $result->{ok}, 'housekeeper run reports success' );
for my $dir ( sort keys %expect ) {
    my ( $want, $label ) = @{ $expect{$dir} };
    if ($want) {
        my $keep = File::Spec->catfile( $dir, 'keep.txt' );
        my $ex = $exact{$dir};
        ok( -d $dir && ( !$ex || ( -f $keep && slurp($keep) eq $ex->[0]
                && ( !defined $ex->[1] || slurp( File::Spec->catfile( $dir, 'runtime.json' ) ) eq $ex->[1] ) ) ), $label );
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
    require Digest::MD5;
    is( $paths->_state_root_key('/tmp/caf' . "\xc3\xa9" . '753/.developer-dashboard'),
        Digest::MD5::md5_hex( $paths->_path_identity( '/tmp/caf' . "\xc3\xa9" . '753/.developer-dashboard' ) ),
        'hashed identity is the md5 of the path identity (Perl=C seat)' );
    if ( $^O eq 'MSWin32' ) { SKIP: { skip 'golden POSIX key: Windows identity judged at proof, never a pass here', 1 } }
    else { is( $paths->_state_root_key('/plain753/.developer-dashboard'),
        '2d3646ad67805fdf4912d461c5a10ae3', 'golden ASCII state key unchanged by the encoding fix' ) }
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

# Maya faults 1-4: command/code/env IN scope whole (Ryan ruling),
# config roads, EnvAudit, indicator text+C, C agreement invalid.
{
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $collectors = Developer::Dashboard::Collector->new( paths => $paths );
    my $runner = Developer::Dashboard::CollectorRunner->new( collectors => $collectors, files => $files, paths => $paths );
    my $text = decode_utf8("caf\xc3\xa9 \xe4\xb8\xad\xe6\x96\x87");
    for my $shape ( [ 'utf8', "caf\xc3\xa9753" ], [ 'latin1', "caf\xe9753" ], [ 'invalid', "x\xff\xfe\x80753" ] ) {
        my ( $name, $leaf ) = @{$shape};
        my $cwd = File::Spec->catdir( $base, $leaf, 'work' );
        my $cmd = File::Spec->catfile( $cwd, 'run.pl' ) . ' --flag';
        $collectors->write_job( "j753$name", { name => "j753$name", cwd => $cwd, command => $cmd,
            code => "open my \$f, '<', '$cwd';", env => { HOME753 => $cwd }, environment => { P753 => $cmd }, note => $text } );
        my $job = $collectors->read_job("j753$name");
        is( hexs( fs_bytes( $job->{command} ) ), hexs($cmd), "job command $name byte-exact (path-field-only fix reds)" );
        is( hexs( fs_bytes( $job->{code} ) ), hexs("open my \$f, '<', '$cwd';"), "job code $name byte-exact" );
        is( hexs( fs_bytes( $job->{env}{HOME753} ) ), hexs($cwd), "job env $name byte-exact" );
        is( hexs( fs_bytes( $job->{environment}{P753} ) ), hexs($cmd), "job environment $name byte-exact" );
        is( $job->{note}, $text, "job Unicode text control $name unchanged (eq is right for flagged text)" );
        $runner->_write_loop_state( "j753$name", { pid => 999999, status => 'running', cwd => $cwd, command => $cmd } );
        is( hexs( fs_bytes( $runner->loop_state("j753$name")->{command} ) ), hexs($cmd), "loop command $name byte-exact" );
        # C agreement every shape, req3 unqualified
        my $root = File::Spec->catdir( $base, $leaf, '.developer-dashboard' );
        my $dir = File::Spec->catdir( $base, 'roots', "c-$name" ); make_path($dir);
        my $file = File::Spec->catfile( $dir, 'runtime.json' );
        write_raw( $file, c_form($root) ); chmod 0600, $file;
        my $meta = $hk->_read_state_metadata($dir);
        is( hexs( fs_bytes( $meta && $meta->{runtime_root} ) ), hexs($root), "C raw $name: Perl reads same bytes" );
        my $dir2 = File::Spec->catdir( $base, 'roots', "p-$name" );
        $paths->_write_state_metadata( $dir2, $root );
        is( slurp( File::Spec->catfile( $dir2, 'runtime.json' ) ), c_form($root),
            "Perl $name metadata byte-identical to C form (no rewrite each other)" );
    }
    # Indicator text label + C raw status.json
    my $ind = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $ind->set_indicator( 'text753', label => $text, icon => 'T', status => 'ok' );
    is( $ind->get_indicator('text753')->{label}, $text, 'Unicode text indicator label unmangled' );
    my $cwd = File::Spec->catdir( $base, "caf\xe9753", 'work' );
    # A real C writer escapes backslash and quote (Ps1Engine.h
    # buf_puts \\\\ / \\\"); raw path BYTES stand, separators
    # escaped. Interpolating the path unescaped staged illegal
    # JSON on Windows (\Users) no writer produces - proof 1505
    # cell 94 and the decode death that left 111-122 unjudged.
    my $esc = $cwd; $esc =~ s/\\/\\\\/g; $esc =~ s/"/\\"/g;
    my $idir = $paths->indicator_dir('craw753'); make_path($idir);
    write_raw( File::Spec->catfile( $idir, 'status.json' ),
        '{"name":"craw753","label":"' . $esc . '","status":"ok"}' );
    my $got = eval { $ind->get_indicator('craw753') };
    is( hexs( fs_bytes( $got && $got->{label} ) ), hexs($cwd), 'C raw indicator label read byte-exact by Perl' );
    # Config roads: file alias, create hash, unrelated save preserves
    my $cfg = Developer::Dashboard::Config->for_paths($paths);
    my $target = File::Spec->catdir( $base, "caf\xe9753", 'target' );
    $cfg->save_global_file_alias( 'f753', File::Spec->catfile( $target, 'x.txt' ) );
    my $fa = Developer::Dashboard::Config->for_paths($paths)->file_aliases->{f753};
    $fa = $fa->{path} if ref $fa eq 'HASH';
    is( hexs( fs_bytes($fa) ), hexs( File::Spec->catfile( $target, 'x.txt' ) ), 'global file alias byte-exact' );
    $cfg->save_global_path_alias( 'create753', $target, create => 1, mode => '0755' );
    my $ca = Developer::Dashboard::Config->for_paths($paths)->path_aliases->{create753};
    my $cap = ref $ca eq 'HASH' ? $ca->{path} : $ca;
    is( hexs( fs_bytes($cap) ), hexs($target), 'create-hash alias path byte-exact' );
    is( ( ref $ca eq 'HASH' ? ( $ca->{create} // '' ) . '/' . ( $ca->{mode} // '' ) : 'bare' ), '1/0755',
        'create-hash create and mode preserved beside the path' );
    my $g = $cfg->_load_writable_global;
    $g->{collectors} = [ { name => 'keep753', cwd => $target, command => "$target/run", env => { H => $target } } ];
    $g->{docker} = { compose => "$target/docker.yml" };
    $cfg->save_global($g);
    $cfg->save_global_path_alias( 'unrelated753', File::Spec->catdir( $base, 'plain' ) );
    my $g2 = Developer::Dashboard::Config->for_paths($paths)->_load_writable_global;
    is( hexs( fs_bytes( $g2->{collectors}[0]{cwd} ) ), hexs($target), 'unrelated alias save preserves collector cwd' );
    is( hexs( fs_bytes( $g2->{collectors}[0]{command} ) ), hexs("$target/run"), 'unrelated save preserves collector command' );
    is( hexs( fs_bytes( $g2->{docker}{compose} ) ), hexs("$target/docker.yml"), 'unrelated save preserves docker path' );
    is( hexs( fs_bytes( $g2->{collectors}[0]{env}{H} ) ), hexs($target), 'unrelated save preserves collector env H' );
    # Skill alias depth-1 fallback
    make_path( File::Spec->catdir( $home, '.developer-dashboard', 'skills', 'alpha753' ) );
    my $ok_skill = eval { $cfg->save_skill_path_alias( ['alpha753'], 's753', $target ); 1 };
    if ($ok_skill) {
        my $sa = Developer::Dashboard::Config->for_paths($paths)->path_aliases->{'alpha753.s753'};
        $sa = $sa->{path} if ref $sa eq 'HASH';
        is( hexs( fs_bytes($sa) ), hexs($target), 'skill path alias byte-exact' );
    } else { fail("skill alias staging: $@") }
    # EnvAudit envfile through a real child rehydration
    require Developer::Dashboard::EnvAudit;
    Developer::Dashboard::EnvAudit->clear;
    Developer::Dashboard::EnvAudit->record( 'K753', 'v', File::Spec->catfile( File::Spec->catdir( $base, "caf\xc3\xa9753" ), '.env' ) );
    Developer::Dashboard::EnvAudit->record( 'L753', 'v', File::Spec->catfile( File::Spec->catdir( $base, "caf\xe9753" ), '.env' ) );
    my $child = File::Spec->catfile( $base, 'audit753.pl' );
    write_raw( $child, "use Developer::Dashboard::EnvAudit; my \$e=Developer::Dashboard::EnvAudit->key(\$ARGV[0]); binmode STDOUT; my \$v=\$e?\$e->{envfile}:'NONE'; require Encode; print utf8::is_utf8(\$v)?Encode::encode_utf8(\$v):\$v;\n" );
    my $out = qx{$^X -Ilib $child K753};
    is( hexs( fs_bytes($out) ), hexs( File::Spec->catfile( File::Spec->catdir( $base, "caf\xc3\xa9753" ), '.env' ) ), 'EnvAudit envfile byte-exact in child' );
    my $out2 = qx{$^X -Ilib $child L753};
    is( hexs( fs_bytes($out2) ), hexs( File::Spec->catfile( File::Spec->catdir( $base, "caf\xe9753" ), '.env' ) ), 'EnvAudit Latin-1 envfile byte-exact in child' );
}

# Hostile combination: one container shared by two fields of a
# stored record. A seen-set that leaves the second occurrence
# original hands flagged text to the byte backend, which writes
# "?" for it - silent data loss, and which field loses depends
# on hash order. Both occurrences must stand byte-exact; a
# cycle may still die, a shared acyclic container may not.
{
    my $cfg = Developer::Dashboard::Config->for_paths($paths);
    my $g = $cfg->_load_writable_global;
    my $chinese = decode_utf8( File::Spec->catdir( $base, "\xe4\xb8\xad\xe6\x96\x87" . '753shared' ) );
    my $shared_env = { H => $chinese, L => File::Spec->catdir( $base, "caf\xe9753" ) };
    my $shared_cmd = [ $chinese, 'run' ];
    $g->{collectors} = [
        { name => 'shared753a', env => $shared_env, command => $shared_cmd },
        { name => 'shared753b', env => $shared_env, command => $shared_cmd },
    ];
    $cfg->save_global($g);
    my $g2 = Developer::Dashboard::Config->for_paths($paths)->_load_writable_global;
    is( join( '/', map { hexs( fs_bytes( $_->{env}{H} ) ) . ':' . hexs( fs_bytes( $_->{env}{L} ) ) } @{ $g2->{collectors} } ),
        join( '/', ( hexs( fs_bytes($chinese) ) . ':' . hexs( File::Spec->catdir( $base, "caf\xe9753" ) ) ) x 2 ),
        'shared env hash stands byte-exact in both collectors, never "?"' );
    is( join( '/', map { hexs( fs_bytes( $_->{command}[0] ) ) . ':' . ( $_->{command}[1] // 'MISSING' ) } @{ $g2->{collectors} } ),
        join( '/', ( hexs( fs_bytes($chinese) ) . ':run' ) x 2 ),
        'shared command array stands byte-exact in both collectors' );
}

# Sharing whole: same hash under two keys of ONE collector (the
# production env/environment shape), a shared subcontainer inside a
# shared container, and the same ref at two depths. A seen reset per
# array element or delete-after-array fix loses one of these.
{
    my $cfg = Developer::Dashboard::Config->for_paths($paths);
    my $g = $cfg->_load_writable_global;
    my $chinese = decode_utf8( File::Spec->catdir( $base, "\xe4\xb8\xad\xe6\x96\x87" . '753dag' ) );
    my $latin = File::Spec->catdir( $base, "caf\xe9753" );
    my $inner = { H => $chinese, L => $latin };
    my $outer = { deep => $inner, H => $chinese };
    $g->{collectors} = [ { name => 'dag753', env => $outer, environment => $outer, extra => $inner } ];
    $cfg->save_global($g);
    my $c = Developer::Dashboard::Config->for_paths($paths)->_load_writable_global->{collectors}[0];
    my $want = hexs( fs_bytes($chinese) ) . ':' . hexs($latin);
    is( join( '/', map { hexs( fs_bytes( $c->{$_}{deep}{H} ) ) . ':' . hexs( fs_bytes( $c->{$_}{deep}{L} ) ) } qw(env environment) ),
        "$want/$want", 'same hash under env and environment stands byte-exact both keys' );
    is( hexs( fs_bytes( $c->{extra}{H} ) ) . ':' . hexs( fs_bytes( $c->{extra}{L} ) ) . ':' . hexs( fs_bytes( $c->{env}{H} ) ),
        "$want:" . hexs( fs_bytes($chinese) ),
        'shared subcontainer at two depths stands byte-exact, never "?"' );
}

# A cycle must die bounded, never hang or recurse without end, and
# the standing config must not be truncated by the failed save.
{
    my $cfg = Developer::Dashboard::Config->for_paths($paths);
    my $file = $cfg->_global_config_file;
    my $before = slurp($file);
    for my $case (qw(self mutual)) {
        my $g = $cfg->_load_writable_global;
        my $a = { name => 'cycle753' };
        if ( $case eq 'self' ) { $a->{env} = $a }
        else { my $b = { back => $a }; $a->{env} = $b }
        $g->{collectors} = [$a];
        my $err;
        {
            local $SIG{ALRM} = sub { die "753HANG\n" };
            # alarm is a no-op on Windows, so the bound that
            # stands on every leg is Perl's own deep-recursion
            # warning: a regressed cycle walk recurses without
            # end and dies here at depth 100, never hangs the
            # file. The product die itself is pure Perl
            # (refaddr in a hash), platform-independent.
            local $SIG{__WARN__} = sub {
                die "753HANG\n" if $_[0] =~ /Deep recursion/;
                warn @_;
            };
            alarm 15;
            eval { $cfg->save_global($g); 1 } or $err = $@;
            alarm 0;
        }
        ok( $err && $err !~ /753HANG/ && slurp($file) eq $before,
            "$case cycle dies bounded, no hang, standing config byte-identical" )
          or diag "err=$err";
    }
}

# App collector signature (requirement 4): the house encoder writes
# the flagged UTF-8 cafe and the unflagged Latin-1 cafe identically,
# so swapping a collector indicator label (a project path in
# production; indicator_collectors projects {name, indicator} only,
# so cwd is not in this signature at all) between the standing
# twins reads unchanged and the indicator never updates. Judged through the real App
# payload road, both signature seats (snapshot and no snapshot);
# the same cwd twice is the unchanged control.
{
    require Developer::Dashboard::Web::App;
    my $ind = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    my $app = bless { prompt => { indicators => $ind },
        config => Developer::Dashboard::Config->for_paths($paths) },
      'Developer::Dashboard::Web::App';
    my $utf = decode_utf8( File::Spec->catdir( $base, "caf\xc3\xa9753" ) );
    my $lat = File::Spec->catdir( $base, "caf\xe9753" );
    my $job = sub { [ { name => $_[1] || 'c753', command => 'true', indicator => { label => $_[0] } } ] };
    # The flag alone is not the update: _indicator_matches compares
    # PRE-FIX with Perl ne/eq (now _same_stored_bytes), under
    # which the flagged UTF-8 cafe and the
    # unflagged Latin-1 cafe are EQUAL, so a distinct signature can
    # still read changed while needs_write stays 0 and the stored
    # indicator keeps the old twin's bytes. Judge the stored record
    # itself after each swap, fresh store so no sync cache answers,
    # on filesystem bytes never eq. Distinct collector per seat, so
    # neither seat's stored cell can green on the other seat's write
    # (or on a write the other seat failed to make).
    my $stored = sub {
        my $rec = Developer::Dashboard::IndicatorStore->new( paths => $paths )
          ->get_indicator( $_[0] ) || {};
        return join '/', map { hexs( fs_bytes( $rec->{$_} ) ) } qw(label configured_label);
    };
    my @seen;
    for my $cwd ( $utf, $utf, $lat ) {
        $app->{_request_config_snapshot} = { indicator_collectors => $job->($cwd) };
        my $u; $app->_page_status_payload( \$u, 0 ); push @seen, $u;
    }
    is( $seen[1], 1, 'signature control: same collector label twice reads unchanged' );
    is( $seen[2], 0, 'snapshot seat: label swapped UTF-8 to Latin-1 twin is a change, indicator updates' );
    is( $stored->('c753'), join( '/', ( hexs( fs_bytes($lat) ) ) x 2 ),
        'snapshot seat: stored label and configured_label are the Latin-1 twin byte-exact, not the old UTF-8 bytes' );
    delete $app->{_request_config_snapshot};
    my $cfg = Developer::Dashboard::Config->for_paths($paths);
    my @else;
    for my $cwd ( $lat, $lat, $utf ) {
        my $g = $cfg->_load_writable_global; $g->{collectors} = $job->( $cwd, 'c753n' ); $cfg->save_global($g);
        $app->{config} = Developer::Dashboard::Config->for_paths($paths);
        my $u; $app->_page_status_payload( \$u, 0 ); push @else, $u;
    }
    is( $else[1], 1, 'no-snapshot control: same collector label twice reads unchanged' );
    is( $else[2], 0, 'no-snapshot seat: label swapped Latin-1 to UTF-8 twin is a change' );
    is( $stored->('c753n'), join( '/', ( hexs( fs_bytes($utf) ) ) x 2 ),
        'no-snapshot seat: stored label and configured_label are the UTF-8 twin byte-exact, not the old Latin-1 bytes' );
}

# Stored escapes (Q round): a \u escape names a character, never a
# byte. Non-ASCII escapes must land as that character's UTF-8
# bytes (distinct from a raw Latin-1 byte), ASCII pairs and valid
# surrogate pairs whole, and a lone surrogate dies loud in the
# backend exactly as the house decoder dies, never mojibake.
{
    my $dec = sub { my $v = eval { Developer::Dashboard::JSON::json_decode_stored( $_[0] ) };
        return $@ ? undef : $v };
    my $p = sub { my $v = $dec->( $_[0] ); return $v ? hexs( fs_bytes( $v->{p} ) ) : 'DIED' };
    is( $p->('{"p":"\\u0041\\u0042"}') . ':' . $p->('{"p":"\\u0041\\u00e9"}'),
        '4142:41c3a9', 'escape: two ASCII escapes and ASCII+non-ASCII whole, no pair misread' );
    is( $p->('{"p":"\\u00e9"}') . ':' . $p->("{\"p\":\"\xe9\"}") . ':' . $p->('{"p":"\\u4e2d\\u6587"}'),
        'c3a9:e9:e4b8ade69687', 'escape: \u00e9 is the character (UTF-8 bytes), raw e9 stays the byte, Chinese escapes true' );
    is( $p->('{"p":"\\ud83d\\ude00"}'), 'f09f9880', 'escape: valid surrogate pair combines whole' );
    # Dying loud judged as dying, per case: a decoder silently
    # returning undef (or any false value) for malformed stored
    # JSON would read to callers as no data, so each case must
    # carry a non-empty error and no value at all.
    my @lone;
    for my $json ( '{"p":"\\ud83dX"}', '{"p":"\\ude00"}', '{"p":"\\ud83d\\u0041"}' ) {
        my $value = eval { Developer::Dashboard::JSON::json_decode_stored($json) };
        my $error = $@;
        push @lone, ( !defined $value && defined $error && $error =~ /\S/ ) ? 1 : 0;
        diag "lone surrogate $json: value=" . ( defined $value ? 'defined' : 'undef' )
          . ' error=' . ( defined $error && $error =~ /\S/ ? 'non-empty' : 'empty' )
          if !$lone[-1];
    }
    is( join( '', @lone ), '111',
        'escape: lone high, lone low and high+ASCII each die loud (non-empty error, no value), never silent undef or mojibake' );
    # One joined cell for the preprocessing shapes a naive \u
    # rewrite corrupts: a literal escaped backslash (the Windows
    # command/path shape) stays backslash+u00e9 text, uppercase
    # hex is the same character, and an escape in a KEY lands as
    # the character's bytes with its value whole.
    my $keyed = $dec->('{"caf\\u00e9":"v753"}');
    my ($key) = $keyed ? keys %{$keyed} : ();
    is( join( ':', $p->('{"p":"\\\\u00e9"}'), $p->('{"p":"\\u00E9"}'),
            defined $key ? hexs( fs_bytes($key) ) . '=' . hexs( fs_bytes( $keyed->{$key} ) ) : 'DIED' ),
        '5c7530306539:c3a9:636166c3a9=76373533',
        'escape: literal escaped backslash stays text, uppercase \\u00E9 true, escape in a key byte-exact' );
}

# Lawful depth: an acyclic structure past 100, under the backend
# maximum, is data, not a cycle. Judged outside the cycle cells'
# 753HANG handler (only Perl's own recursion warning is silenced
# here, lawful depth being the point), depth counted back whole
# and the leaf byte-exact, so a depth cap at 100, a truncation
# or a silent drop reds by name. Stored depth is not ruled
# bounded.
{
    my $leaf = { p => "caf\xe9753deep", t => decode_utf8("\xe4\xb8\xad\xe6\x96\x87") };
    my $deep = $leaf;
    $deep = { n => $deep } for 1 .. 200;
    my $round = eval {
        local $SIG{__WARN__} = sub { warn $_[0] if $_[0] !~ /Deep recursion/ };
        Developer::Dashboard::JSON::json_decode_stored(
            Developer::Dashboard::JSON::json_encode_stored($deep) );
    };
    my $error = $@;
    my $depth = 0;
    my $node  = $round;
    while ( ref $node eq 'HASH' && exists $node->{n} ) { $depth++; $node = $node->{n} }
    is( $error ? 'DIED' : join( ':', $depth, hexs( fs_bytes( ref $node eq 'HASH' ? $node->{p} : undef ) ), hexs( fs_bytes( ref $node eq 'HASH' ? $node->{t} : undef ) ) ),
        '200:636166e937353364656570:e4b8ade69687',
        'lawful deep200 acyclic stored JSON round-trips whole, leaf Latin-1 and Chinese byte-exact' )
      or diag "deep200 error: $error";
}

# Proof 1505 deciding shape on EVERY leg, not only Windows: a
# backslash path with a raw Latin-1 byte, C-escaped separators,
# read byte-exact and the file itself carrying the escaped form.
{
    my $label = "C:\\Users\\x753\\caf\xe9753\\work";
    my $esc = $label; $esc =~ s/\\/\\\\/g; $esc =~ s/"/\\"/g;
    my $ind = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    my $dir = $paths->indicator_dir('win753'); make_path($dir);
    my $file = File::Spec->catfile( $dir, 'status.json' );
    write_raw( $file, '{"name":"win753","label":"' . $esc . '","status":"ok"}' );
    my $got = eval { $ind->get_indicator('win753') };
    is( hexs( fs_bytes( $got && $got->{label} ) ) . ':' . ( slurp($file) =~ /C:\\\\Users/ ? 1 : 0 ),
        hexs($label) . ':1',
        'C raw Windows backslash label with raw Latin-1 byte read byte-exact, separators escaped in file' );
}

# Red record, master 7a67221382ba, Linux: see record 753-maya-delta
# (defect reds named there; controls green). Fixed plan below.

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
