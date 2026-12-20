use strict;
use warnings;

use Archive::Tar ();
use Capture::Tiny qw(capture);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::PP ();
use Test::More;

# Issue 726: the shipped META says dynamic_config 0 while runtime
# prereqs are OS-conditional (Win32::API and Win32API::File,
# MSWin32 only in Makefile.PL and cpanfile, absent from META).
# dynamic_config 0 tells a META-static installer the META list is
# complete as-is, so it would miss both modules on Windows.
#
# The deciding evidence is the tarball META read back, never a
# dist.ini line: core Dist::Zilla hard-codes dynamic_config 0 in
# _build_distmeta, the root has no such attribute and [MetaConfig]
# only dumps x_Dist_Zilla, so a root or MetaConfig line is a
# vacuous green while META still says 0. Three roads, in order:
#
# (1) Unpacked mode: a META.json at the root with NO dist.ini
#     beside it is judged directly, META.yml beside it. A root
#     META never bypasses the checkout cells when dist.ini
#     stands: a fake or stale generated META in a checkout with
#     no provider must still red on the provider cell.
# (2) DD_726_TARBALL naming a built tarball (Peter's dzil smoke,
#     a named merge precondition for 726): its META.json,
#     META.yml, carriers and exclusions are read back out of the
#     archive itself. dzil is not run by prove - it is a release
#     tool with author plugins, absent on the proof legs. The
#     gate is bound in the pin, not paper: with DD_RELEASE_GATE=1
#     and no DD_726_TARBALL this cell REDS, never skip-greens, so
#     no release gate can pass without the smoke. An ordinary
#     checkout run skips by name; a skip is never a pass. The
#     tarball cells decide plugin reality - a text judge cannot
#     tell an unreachable, syntax-broken or string-only plugin
#     from an honest one, but such a plugin builds no tarball
#     saying 1, and the bound gate reds either way. The archive
#     is also tied to this checkout: META.json (and META.yml)
#     version and the single archive top directory must be the
#     exact dist.ini name-version, so a stale honest tarball from
#     another version, or an old 1.00 one a glob picked up, reds.
#     A SAME-version stale tarball cannot be closed by any pin
#     (with the identical shipped inc plugin), and this pin does not claim
#     to: freshness is Ryan's Peter dispatch verbatim - clean
#     checkout at the exact named head, empty output directory
#     with no pre-existing tarball, dzil build must exit 0 or the
#     gate stops, never a fallback to any existing archive,
#     DD_RELEASE_GATE=1 and DD_726_TARBALL set to the archive that
#     build just produced by its exact path, never a glob, then
#     t/1259 in that checkout.
# (3) Checkout mode: what prove can decide without dzil is whether
#     an honest MetaProvider stands at all - the ruled road is a
#     local inc plugin only, never non-core [Metadata] - judged
#     by one judge that is itself
#     run over staged vacuous and honest shapes first, so a
#     dist.ini-only line reds here too and the judge cannot pass
#     on an empty or commented claim. The judge resolves a class
#     exactly as Dist::Zilla does: Config::MVP::Reader puts the
#     CWD, never inc/, on @INC, so inc::DynamicConfig is
#     inc/DynamicConfig.pm and [=DynamicMeta] beside
#     inc/DynamicMeta.pm is unloadable, however honest its text.
#     Only an inc:: class can be honest, it must not be excluded
#     by GatherDir or MANIFEST.SKIP, and the tarball cells read
#     that exact file back shipped, unindexed in provides, with
#     no MetaNoIndex line demanded.
#
# Either way neither Windows module may land unconditional in
# META or dist.ini, both carriers are run at both operating
# systems (never read as text), no [OSPrereqs]/[DynamicPrereqs]/
# generated [MakeMaker] may replace the hand Makefile.PL, and its
# XS, share and helper seats stand.

my $ROOT = File::Spec->catdir( $Bin, '..' );

sub _slurp {
    my ($path) = @_;
    open my $fh, '<', $path or die "read $path: $!";
    local $/;
    my $text = <$fh>;
    close $fh;
    return defined $text ? $text : '';
}

my $stage = tempdir( CLEANUP => 1 );
my $write = sub {
    my ( $path, $text ) = @_;
    make_path( dirname($path) );
    open my $fh, '>', $path or die "write $path: $!";
    print {$fh} $text;
    close $fh or die "close $path: $!";
    return $path;
};

# ---- the carriers, run, never read (the t/1215 technique) ----
my $cpan_probe = $write->( File::Spec->catfile( $stage, 'cpan726.pl' ), <<'CPAN' );
use strict;
use warnings;
my ( $os, $file ) = @ARGV;
our $phase = 'runtime';
sub requires   { print join( "\t", $phase, 'requires',   $_[0] ), "\n" }
sub recommends { print join( "\t", $phase, 'recommends', $_[0] ), "\n" }
sub suggests   { print join( "\t", $phase, 'suggests',   $_[0] ), "\n" }
sub conflicts  { print join( "\t", $phase, 'conflicts',  $_[0] ), "\n" }
sub on { my ( $name, $code ) = @_; local $phase = $name; $code->() }
local $^O = $os;
my $ok = do $file;
die "cpanfile: $@" if $@;
die "cpanfile: $!" if !defined $ok;
CPAN

my $stub = File::Spec->catdir( $stage, 'stub' );
$write->( File::Spec->catfile( $stub, 'ExtUtils', 'MakeMaker.pm' ), <<'MM' );
package ExtUtils::MakeMaker;
use strict;
use warnings;
use Exporter qw(import);
our @EXPORT = qw(WriteMakefile);
sub WriteMakefile {
    my %args = @_;
    for my $seat (
        [ configure => $args{CONFIGURE_REQUIRES} ],
        [ build     => $args{BUILD_REQUIRES} ],
        [ runtime   => $args{PREREQ_PM} ],
        [ test      => $args{TEST_REQUIRES} ],
      )
    {
        my ( $phase, $reqs ) = @$seat;
        print join( "\t", $phase, 'requires', $_ ), "\n" for sort keys %{ $reqs || {} };
    }
    for my $meta ( grep { ref $_ eq 'HASH' } @args{qw(META_MERGE META_ADD)} ) {
        my $prereqs = ref $meta->{prereqs} eq 'HASH' ? $meta->{prereqs} : {};
        for my $phase ( sort keys %$prereqs ) {
            next if ref $prereqs->{$phase} ne 'HASH';
            for my $relation ( sort keys %{ $prereqs->{$phase} } ) {
                next if ref $prereqs->{$phase}{$relation} ne 'HASH';
                print join( "\t", $phase, $relation, $_ ), "\n"
                  for sort keys %{ $prereqs->{$phase}{$relation} };
            }
        }
    }
    print join( "\t", 'xs', 'file', $_ ), "\n" for sort keys %{ $args{XS} || {} };
    print join( "\t", 'object', 'value', $args{OBJECT} // '' ), "\n";
    print join( "\t", 'exe', 'file', $_ ), "\n" for @{ $args{EXE_FILES} || [] };
    return 1;
}
1;
MM
$write->( File::Spec->catfile( $stub, 'File', 'ShareDir', 'Install.pm' ), <<'SD' );
package File::ShareDir::Install;
use strict;
use warnings;
use Exporter qw(import);
our @EXPORT_OK = qw(install_share);
sub install_share { print join( "\t", 'share', @_ ), "\n"; return }
sub postamble { return '' }
1;
SD
my $make_probe = $write->( File::Spec->catfile( $stage, 'make726.pl' ), <<'MAKE' );
use strict;
use warnings;
my ( $os, $file ) = @ARGV;
local $^O = $os;
my $ok = do $file;
die "Makefile.PL: $@" if $@;
die "Makefile.PL: $!" if !defined $ok;
print join( "\t", 'postamble', 'defined', ( defined &MY::postamble ? 1 : 0 ) ), "\n";
MAKE

sub _run_carrier {
    my ( $probe, $os, $path, @inc ) = @_;
    my ( $out, $err, $exit ) = capture {
        system( $^X, ( map { "-I$_" } @inc ), $probe, $os, $path );
    };
    my %seen;
    for my $line ( split /\r?\n/, $out ) {
        my ( $phase, $kind, $name ) = split /\t/, $line;
        $seen{$phase}{$name} = $kind if defined $name && defined $kind;
        push @{ $seen{_lines} }, $line;
    }
    return ( \%seen, $exit, $err );
}

# Every prereq phase a carrier run printed that names a Windows
# module, any relation. Build seats (xs, exe, share, postamble,
# object) are not prereq phases.
sub _win32_phases {
    my ($seen) = @_;
    my %seat = map { $_ => 1 } qw(_lines xs exe share postamble object);
    return [
        sort grep {
            !$seat{$_}
              && ( exists $seen->{$_}{'Win32::API'} || exists $seen->{$_}{'Win32API::File'} )
        } keys %$seen
    ];
}

sub _judge_carriers {
    my ( $label, $cpanfile, $makefile ) = @_;
    for my $seat (
        [ 'cpanfile',    $cpan_probe, $cpanfile ],
        [ 'Makefile.PL', $make_probe, $makefile, $stub ],
      )
    {
        my ( $name, $probe, $path, @inc ) = @$seat;
        my ( $win, $wexit, $werr ) = _run_carrier( $probe, 'MSWin32', $path, @inc );
        my ( $lin, $lexit, $lerr ) = _run_carrier( $probe, 'linux',   $path, @inc );
        my ( $mac, $mexit, $merr ) = _run_carrier( $probe, 'darwin',  $path, @inc );
        ok( $wexit == 0 && $lexit == 0 && $mexit == 0
              && ( $win->{runtime}{'Dancer2'} // '' ) eq 'requires'
              && ( $lin->{runtime}{'Dancer2'} // '' ) eq 'requires'
              && keys %{ $lin->{configure} || {} }
              && ( $lin->{test}{'Test::Harness'} // '' ) eq 'requires'
              && keys %{ $win->{configure} || {} },
            "726 carrier premise ($label): $name runs whole at MSWin32, linux and darwin and its configure, runtime and test phases are all read back, so no cell below judges an empty or runtime-only run" )
          or diag "win=$wexit/$werr linux=$lexit/$lerr darwin=$mexit/$merr";
        ok( ( $win->{runtime}{'Win32::API'} // '' ) eq 'requires'
              && ( $win->{runtime}{'Win32API::File'} // '' ) eq 'requires',
            "726 carrier ($label): $name still requires Win32::API and Win32API::File at runtime on MSWin32, unchanged in effect" )
          or diag "runtime=[@{[ sort keys %{ $win->{runtime} || {} } ]}]";
        ok( !@{ _win32_phases($lin) } && !@{ _win32_phases($mac) },
            "726 carrier control ($label): $name asks for neither Windows module in ANY phase on linux or darwin, configure, build and test included, not runtime alone" )
          or diag "linux phases=[@{ _win32_phases($lin) }] darwin phases=[@{ _win32_phases($mac) }]";
        if ( $name eq 'Makefile.PL' ) {
            ok( ( $lin->{xs}{'xlib/HtmlEscape.xs'} // '' ) eq 'file'
                  && ( grep { /\Ashare\tdist\tshare\z/ } @{ $lin->{_lines} || [] } )
                  && ( $lin->{postamble}{'1'} // '' ) eq 'defined'
                  && ( $lin->{exe}{'bin/d2'} // '' ) eq 'file',
                "726 hand build ($label): Makefile.PL still hands WriteMakefile the XS bundle and bin/d2, installs the dist share, and defines the helper postamble, so no release plugin replaced or broke the hand build" )
              or diag "lines=[@{[ grep { !/\A(?:runtime|test)\t/ } @{ $lin->{_lines} || [] } ]}]";
        }
    }
    return;
}

# ---- META, judged as data ----
sub _meta_prereq_modules {
    my ($meta) = @_;
    my %module;
    my $prereqs = ref $meta->{prereqs} eq 'HASH' ? $meta->{prereqs} : {};
    for my $phase ( keys %$prereqs ) {
        next if ref $prereqs->{$phase} ne 'HASH';
        for my $relation ( keys %{ $prereqs->{$phase} } ) {
            next if ref $prereqs->{$phase}{$relation} ne 'HASH';
            $module{$_} = 1 for keys %{ $prereqs->{$phase}{$relation} };
        }
    }
    return \%module;
}

sub _judge_meta {
    my ( $label, $json_text, $yml_text ) = @_;
    my $meta = eval { JSON::PP->new->decode($json_text) };
    my $modules = ref $meta eq 'HASH' ? _meta_prereq_modules($meta) : {};
    ok( ref $meta eq 'HASH' && ( $meta->{name} // '' ) eq 'Developer-Dashboard'
          && $modules->{'Dancer2'},
        "726 META premise ($label): META.json decodes whole as this dist with its standing prereqs read back, so the cells below never judge an empty or foreign record" )
      or diag "decode error=$@ name=" . ( ref $meta eq 'HASH' ? ( $meta->{name} // 'none' ) : 'not a hash' );
    $meta = {} if ref $meta ne 'HASH';
    ok( defined $meta->{dynamic_config} && $meta->{dynamic_config} eq '1',
        "726 META ($label): shipped META.json says dynamic_config 1, honestly, so a META-static installer runs configure instead of trusting a list that cannot carry the MSWin32-only modules" )
      or diag "dynamic_config=" . ( $meta->{dynamic_config} // 'absent' );
    ok( !$modules->{'Win32::API'} && !$modules->{'Win32API::File'},
        "726 META control ($label): neither Windows module stands in any META prereq phase or relation, so Linux and macOS installs are never asked for them" )
      or diag "modules=[@{[ sort keys %$modules ]}]";
    my %install;
    my $phases = ref $meta->{prereqs} eq 'HASH' ? $meta->{prereqs} : {};
    for my $phase (qw(configure build runtime test)) {
        next if ref $phases->{$phase} ne 'HASH';
        for my $relation ( keys %{ $phases->{$phase} } ) {
            next if ref $phases->{$phase}{$relation} ne 'HASH';
            $install{$_} = 1 for keys %{ $phases->{$phase}{$relation} };
        }
    }
    ok( !( grep { /\A(?:Moose|Dist::Zilla(?:::.*)?)\z/ } keys %install ),
        "726 META control ($label): the inc MetaProvider leaks no Moose or Dist::Zilla into any install prereq phase, so AutoPrereqs scanning inc/ would red here rather than ship a release tool as a runtime dependency; develop is not judged" )
      or diag "install=[@{[ sort keys %install ]}]";
    if ( defined $yml_text ) {
        my @dynamic = $yml_text =~ /^dynamic_config:\s*'?([0-9]+)'?\s*$/mg;
        ok( $yml_text =~ /^name:\s*Developer-Dashboard\s*$/m
              && @dynamic == 1 && $dynamic[0] eq '1'
              && $yml_text !~ /Win32::API|Win32API::File/,
            "726 META ($label): shipped META.yml is this dist, says dynamic_config 1 exactly once, and names neither Windows module" )
          or diag "dynamic=[@dynamic]";
    }
    return $meta;
}

# Is a tarball this checkout's dist, at this version? One top
# directory only, exact name-version, META.json version exact,
# META.yml version exact where it stands. A same-version stale
# archive passes this by necessity - freshness is the smoke
# dispatch, named in the header, never claimed here.
sub _tarball_tied {
    my ( $tops, $meta, $yml_text, $name, $version ) = @_;
    return 0 if !defined $name || !defined $version || $name eq '' || $version eq '';
    return 0 if ref $meta ne 'HASH';
    my %top = map { $_ => 1 } @$tops;
    return 0 if keys %top != 1 || !$top{"$name-$version"};
    return 0 if ( $meta->{name} // '' ) ne $name;
    return 0 if !defined $meta->{version} || $meta->{version} ne $version;
    if ( defined $yml_text ) {
        my @yml_version = $yml_text =~ /^version:\s*'?([^'\s]+)'?\s*$/mg;
        return 0 if @yml_version != 1 || $yml_version[0] ne $version;
    }
    return 1;
}

# ---- the honest-provider judge ----
# Dist::Zilla reads dist.ini through Config::INI::Reader, so
# this parser is that reader, not a guess at it: whole comment
# lines dropped, inline comments stripped s/\s+;.*$//, and a
# header is /^\s*\[\s*(.+?)\s*\]\s*$/. A stricter parser here
# greens a dist.ini Dist::Zilla reads differently - an indented,
# tab-indented or trailing-comment [Metadata / Later] at 0, or
# an indented [Prereqs / Extra] Windows line.
sub _parse_dist_ini {
    my ($text) = @_;
    my @sections = ( [ '', '' ] );
    for my $line ( split /\r?\n/, $text ) {
        next if $line =~ /\A\s*;/;
        $line =~ s/\s+;.*\z//;
        if ( $line =~ /\A\s*\[\s*(.+?)\s*\]\s*\z/ ) { push @sections, [ $1, '' ]; next }
        $sections[-1][1] .= "$line\n";
    }
    return \@sections;
}

sub _plugin_class {
    my ($name) = @_;
    $name =~ s{\s*/.*\z}{};
    $name =~ s/\A\s+//;
    $name =~ s/\s+\z//;
    return $1 if $name =~ /\A=\s*(\S+)\z/;
    return "Dist::Zilla::Plugin::$name";
}

sub _code_only {
    my ($text) = @_;
    $text =~ s/^__(?:END|DATA)__[^\n]*.*\z//ms;
    $text =~ s/^=[A-Za-z].*?^=cut[^\n]*//gms;
    $text =~ s/(?:\A|(?<=\s))#[^\n]*//g;
    return $text;
}

sub _sub_body {
    my ( $code, $name ) = @_;
    return undef if $code !~ /\bsub\s+\Q$name\E\s*\{/g;
    my $start = pos($code) - 1;
    my $depth = 0;
    for my $i ( $start .. length($code) - 1 ) {
        my $c = substr( $code, $i, 1 );
        $depth++ if $c eq '{';
        $depth-- if $c eq '}';
        return substr( $code, $start, $i - $start + 1 ) if $depth == 0;
    }
    return undef;
}

# Is a tree-relative file kept out of the tarball? GatherDir
# exclude_match and exclude_filename, prune_directory on any
# directory above it, and MANIFEST.SKIP (ManifestSkip reads it
# in the dzil build too). Patterns are the files' own regexes.
sub _packaging_excluded {
    my ( $dist_text, $root, $rel ) = @_;
    my @parts = split m{/}, $rel;
    my @dirs  = map { join '/', @parts[ 0 .. $_ ] } 0 .. $#parts - 1;
    my $matches = sub {
        my ( $pattern, $value ) = @_;
        my $ok = eval { $value =~ /$pattern/ ? 1 : 0 };
        return $ok ? 1 : 0;
    };
    for my $section ( @{ _parse_dist_ini($dist_text) } ) {
        my $body = $section->[1];
        return 1 if grep { $matches->( $_, $rel ) }
          $body =~ /^\s*exclude_match\s*=\s*(.+?)\s*$/mg;
        return 1 if grep { $_ eq $rel || $_ eq $parts[-1] }
          $body =~ /^\s*exclude_filename\s*=\s*(.+?)\s*$/mg;
        for my $pattern ( $body =~ /^\s*prune_directory\s*=\s*(.+?)\s*$/mg ) {
            return 1 if grep { $matches->( $pattern, $_ ) } @dirs;
        }
    }
    my $skip = File::Spec->catfile( $root, 'MANIFEST.SKIP' );
    if ( -f $skip ) {
        for my $line ( split /\r?\n/, _slurp($skip) ) {
            $line =~ s/\A\s+//; $line =~ s/\s+\z//;
            next if $line eq '' || $line =~ /\A#/;
            return 1 if $matches->( $line, $rel );
        }
    }
    return 0;
}

# The ruled road is a local inc MetaProvider only: non-core
# [Metadata] is never honest here, however spelled, and no
# release machine provisions it. A class is resolved as
# Dist::Zilla resolves it - the CWD on @INC, so the class split
# on :: under the root, inc::DynamicConfig to
# inc/DynamicConfig.pm, never inc/ prepended a second time and
# never inc/ searched for a bare name. Any loadable provider
# file in the tree has its claim counted, so a second provider
# beside the honest one reds; only an inc:: class whose file
# ships unexcluded can be the honest one. Exactly one
# dynamic_config claim may stand in the whole file.
sub _honest_provider {
    my ( $dist_text, $root ) = @_;
    my @honest; my $claims = 0;
    for my $section ( @{ _parse_dist_ini($dist_text) } ) {
        my ( $name, $body ) = @$section;
        next if $name eq '';
        my $class = _plugin_class($name);
        if ( $class eq 'Dist::Zilla::Plugin::Metadata' ) {
            my @dynamic = $body =~ /^\s*dynamic_config\s*=\s*(\S+)\s*$/mg;
            $claims += @dynamic;
            next;
        }
        next if $class !~ /\A[A-Za-z_]\w*(?:::[A-Za-z_]\w*)*\z/;
        my $rel  = join( '/', split( /::/, $class ) ) . '.pm';
        my $path = File::Spec->catfile( $root, split( m{/}, $rel ) );
        next if !-f $path;
        my $code = _code_only( _slurp($path) );
        next if $code !~ /^\s*package\s+\Q$class\E\s*;/m;
        next if $code !~ /\bwith\b[^;]*Dist::Zilla::Role::MetaProvider/s;
        my $metadata = _sub_body( $code, 'metadata' );
        next if !defined $metadata;
        my @dynamic = $metadata =~ /['"]?dynamic_config['"]?\s*=>/g;
        $claims += @dynamic;
        next if $class !~ /\Ainc::/;
        next if _packaging_excluded( $dist_text, $root, $rel );
        next if $metadata =~ /dynamic_config['"]?\s*=>\s*'?0'?\b/;
        next if $metadata =~ /\breturn\s*(?:\{\s*\}|undef|\(\s*\))\s*;/;
        push @honest, $class
          if $metadata =~ /\breturn\b[^;]*['"]?dynamic_config['"]?\s*=>\s*'?1'?\b/s;
    }
    return $claims == 1 && @honest == 1 ? $honest[0] : undef;
}

# A Windows module declared unconditional in any Prereqs section,
# any phase, leading whitespace included - dist.ini is INI, an
# indented line is still a declaration.
sub _unconditional_win32 {
    my ($sections) = @_;
    return [
        grep {
            $_->[0] ne ''
              && _plugin_class( $_->[0] ) eq 'Dist::Zilla::Plugin::Prereqs'
              && $_->[1] =~ /^\s*Win32(?:::API|API::File)\s*=/m
        } @$sections
    ];
}

# The judge over staged shapes first: every vacuous spelling the
# ticket names must red, every honest one must green, or the
# checkout cell below proves nothing.
{
    my $plugin = sub {
        my ( $dir, $code ) = @_;
        $write->( File::Spec->catfile( $dir, 'inc', 'DynamicMeta.pm' ), $code );
        return $dir;
    };
    my $honest = <<'PM';
package inc::DynamicMeta;
use Moose;
with 'Dist::Zilla::Role::MetaProvider';
sub metadata { return { dynamic_config => 1 } }
1;
PM
    my $bare = $honest =~ s/package inc::DynamicMeta;/package DynamicMeta;/r;
    my @shapes = (
        [ 'no provider at all, the master shape', "[MetaJSON]\n", undef, 0 ],
        [ 'a root dynamic_config line', "dynamic_config = 1\n[MetaJSON]\n", undef, 0 ],
        [ 'a MetaConfig dynamic_config line', "[MetaConfig]\ndynamic_config = 1\n", undef, 0 ],
        [ 'Metadata at 0', "[Metadata]\ndynamic_config = 0\n", undef, 0 ],
        [ 'Metadata at 1 then 0', "[Metadata]\ndynamic_config = 1\ndynamic_config = 0\n", undef, 0 ],
        [ 'Metadata commented out', "; [Metadata]\n; dynamic_config = 1\n[MetaJSON]\n", undef, 0 ],
        [ 'non-core Metadata at 1, the ruled-out road', "[Metadata]\ndynamic_config = 1\n", undef, 0 ],
        [ 'Metadata full class at 1, ruled out however spelled', "[=Dist::Zilla::Plugin::Metadata]\ndynamic_config = 1\n", undef, 0 ],
        [ 'a local section with no inc file', "[=inc::DynamicMeta]\n", undef, 0 ],
        [ 'a local inc MetaProvider returning 1, CWD-resolved', "[=inc::DynamicMeta]\n", $honest, 1 ],
        [ 'the unloadable bare name beside inc/DynamicMeta.pm, Dist::Zilla puts the CWD never inc/ on the path',
            "[=DynamicMeta]\n", $bare, 0 ],
        [ 'the inc class without the equals, so Dist::Zilla::Plugin:: is prepended',
            "[inc::DynamicMeta]\n", $honest, 0 ],
        [ 'a local plugin returning 0', "[=inc::DynamicMeta]\n",
            $honest =~ s/=> 1/=> 0/r, 0 ],
        [ 'a local plugin with no MetaProvider role', "[=inc::DynamicMeta]\n",
            $honest =~ s/with 'Dist::Zilla::Role::MetaProvider';//r, 0 ],
        [ 'the claim only in a comment and POD', "[=inc::DynamicMeta]\n",
            "package inc::DynamicMeta;\nuse Moose;\nwith 'Dist::Zilla::Role::MetaProvider';\n"
              . "# sub metadata { return { dynamic_config => 1 } }\nsub metadata { return {} }\n1;\n"
              . "=head1 X\n\nsub metadata { return { dynamic_config => 1 } }\n\n=cut\n", 0 ],
        [ 'the claim after an empty return', "[=inc::DynamicMeta]\n",
            $honest =~ s/sub metadata \{ return/sub metadata { return {}; return/r, 0 ],
        [ 'a package that is not the section class', "[=inc::DynamicMeta]\n",
            $honest =~ s/package inc::DynamicMeta;/package Other;/r, 0 ],
        [ 'a second provider at 0 after an honest local 1',
            "[=inc::DynamicMeta]\n[Metadata / Later]\ndynamic_config = 0\n", $honest, 0 ],
        [ 'two claims at 1, local and Metadata',
            "[=inc::DynamicMeta]\n[Metadata / Later]\ndynamic_config = 1\n", $honest, 0 ],
        [ 'Metadata at 1 beside a local MetaProvider at 1',
            "[Metadata]\ndynamic_config = 1\n[=inc::DynamicMeta]\n", $honest, 0 ],
        [ 'an indented Metadata line at 1, still the ruled-out road', "[Metadata]\n  dynamic_config = 1\n", undef, 0 ],
        [ 'a second provider at 0 under an indented header',
            "[=inc::DynamicMeta]\n  [Metadata / Later]\ndynamic_config = 0\n", $honest, 0 ],
        [ 'a second provider at 0 under a tab-indented header',
            "[=inc::DynamicMeta]\n\t[Metadata / Later]\ndynamic_config = 0\n", $honest, 0 ],
        [ 'a second provider at 0 under a trailing-comment header',
            "[=inc::DynamicMeta]\n[Metadata / Later] ; later wins\ndynamic_config = 0\n", $honest, 0 ],
        [ 'an honest local provider under an indented header',
            "  [=inc::DynamicMeta]\n", $honest, 1 ],
        [ 'an honest local provider under a trailing-comment header',
            "[=inc::DynamicMeta] ; honest, because carriers are conditional\n", $honest, 1 ],
        [ 'the honest plugin kept out by GatherDir exclude_match',
            "[GatherDir]\nexclude_match = ^inc/\n[=inc::DynamicMeta]\n", $honest, 0 ],
        [ 'the honest plugin kept out by prune_directory',
            "[GatherDir]\nprune_directory = ^inc\$\n[=inc::DynamicMeta]\n", $honest, 0 ],
        [ 'the honest plugin kept out by exclude_filename',
            "[GatherDir]\nexclude_filename = DynamicMeta.pm\n[=inc::DynamicMeta]\n", $honest, 0 ],
        [ 'a GatherDir exclusion that touches no inc file',
            "[GatherDir]\nexclude_match = ^logs/\nprune_directory = ^logs\$\n[=inc::DynamicMeta]\n", $honest, 1 ],
    );
    for my $i ( 0 .. $#shapes ) {
        my ( $label, $dist, $code, $wanted ) = @{ $shapes[$i] };
        my $dir = File::Spec->catdir( $stage, "shape$i" );
        make_path($dir);
        $plugin->( $dir, $code ) if defined $code;
        my $got = _honest_provider( $dist, $dir ) ? 1 : 0;
        is( $got, $wanted,
            "726 judge: $label is " . ( $wanted ? 'an honest provider' : 'no honest provider, however the line is spelled' ) );
    }
    # Shapes the one-file table cannot stage: a stray root module
    # Dist::Zilla could load but the ruling refuses, a second
    # loadable provider beside the honest one, the dead inc/inc
    # copy, and MANIFEST.SKIP keeping the plugin out.
    my $root_only = File::Spec->catdir( $stage, 'shape-root' );
    $write->( File::Spec->catfile( $root_only, 'DynamicMeta.pm' ), $bare );
    is( _honest_provider( "[=DynamicMeta]\n", $root_only ) ? 1 : 0, 0,
        '726 judge: a stray root DynamicMeta.pm is no honest provider, the ruled road is inc only' );
    $plugin->( $root_only, $honest );
    is( _honest_provider( "[=inc::DynamicMeta]\n[=DynamicMeta]\n", $root_only ) ? 1 : 0, 0,
        '726 judge: a second loadable provider beside the honest inc one is a second claim, never ignored for standing outside inc' );
    my $dead = File::Spec->catdir( $stage, 'shape-dead' );
    $write->( File::Spec->catfile( $dead, 'inc', 'inc', 'DynamicMeta.pm' ), $honest );
    is( _honest_provider( "[=inc::DynamicMeta]\n", $dead ) ? 1 : 0, 0,
        '726 judge: only a dead inc/inc copy standing is no provider, the judge reads the file Dist::Zilla loads' );
    my $skipped = File::Spec->catdir( $stage, 'shape-skip' );
    $plugin->( $skipped, $honest );
    $write->( File::Spec->catfile( $skipped, 'MANIFEST.SKIP' ), "^inc/\n" );
    is( _honest_provider( "[=inc::DynamicMeta]\n", $skipped ) ? 1 : 0, 0,
        '726 judge: the honest plugin kept out by MANIFEST.SKIP is no honest provider, the plugin ships' );
}

{
    my @prereq_shapes = (
        [ 'an indented Win32::API declaration', "[Prereqs]\n Win32::API = 0\n", 1 ],
        [ 'a tab-indented Win32API::File in a test phase',
            "[Prereqs / TestRequires]\n\tWin32API::File = 0\n", 1 ],
        [ 'a commented Windows line', "[Prereqs]\n; Win32::API = 0\nDancer2 = 0\n", 0 ],
        [ 'a clean Prereqs section', "[Prereqs]\nDancer2 = 0\n", 0 ],
        [ 'Win32::API under an indented Prereqs header',
            "  [Prereqs / Extra]\nWin32::API = 0\n", 1 ],
        [ 'Win32::API under a tab-indented Prereqs header',
            "\t[Prereqs / Extra]\nWin32::API = 0\n", 1 ],
        [ 'Win32::API under a trailing-comment Prereqs header',
            "[Prereqs / Extra] ; extra\nWin32::API = 0\n", 1 ],
    );
    for my $shape (@prereq_shapes) {
        my ( $label, $dist, $wanted ) = @$shape;
        is( @{ _unconditional_win32( _parse_dist_ini($dist) ) } ? 1 : 0, $wanted,
            "726 judge: $label is " . ( $wanted ? 'an unconditional Windows declaration, however indented' : 'no unconditional Windows declaration' ) );
    }
    is_deeply(
        _win32_phases( { configure => { 'Win32::API' => 'requires' },
                         test => { 'Win32API::File' => 'requires' },
                         runtime => { Dancer2 => 'requires' }, xs => {} } ),
        [qw(configure test)],
        '726 judge: a Windows module in configure or test is named as such, so the carrier control cannot judge runtime alone' );
}

# The tie judge over staged archives first, like the provider
# judge: the exact archive greens, every stale or foreign one
# reds, or the tarball cell below proves nothing.
{
    my $yml = "name: Developer-Dashboard\nversion: '6.59'\ndynamic_config: 1\n";
    my $meta = { name => 'Developer-Dashboard', version => '6.59' };
    my @tie_shapes = (
        [ 'the exact name-version archive', [ 'Developer-Dashboard-6.59' ], $meta, $yml, 1 ],
        [ 'an old 1.00 tarball, top and META alike', [ 'Developer-Dashboard-1.00' ],
            { name => 'Developer-Dashboard', version => '1.00' },
            "name: Developer-Dashboard\nversion: '1.00'\ndynamic_config: 1\n", 0 ],
        [ 'a stale honest META under the current top directory',
            [ 'Developer-Dashboard-6.59' ], { name => 'Developer-Dashboard', version => '6.58' }, $yml, 0 ],
        [ 'the current META under a stale top directory',
            [ 'Developer-Dashboard-6.58' ], $meta, $yml, 0 ],
        [ 'two top directories in one archive',
            [ 'Developer-Dashboard-6.59', 'Developer-Dashboard-6.58' ], $meta, $yml, 0 ],
        [ 'a foreign dist at the same version', [ 'Other-Dist-6.59' ],
            { name => 'Other-Dist', version => '6.59' }, $yml, 0 ],
        [ 'META.yml left at the old version', [ 'Developer-Dashboard-6.59' ], $meta,
            "name: Developer-Dashboard\nversion: '1.00'\ndynamic_config: 1\n", 0 ],
        [ 'no version in META at all', [ 'Developer-Dashboard-6.59' ],
            { name => 'Developer-Dashboard' }, $yml, 0 ],
    );
    for my $shape (@tie_shapes) {
        my ( $label, $tops, $record, $text, $wanted ) = @$shape;
        is( _tarball_tied( $tops, $record, $text, 'Developer-Dashboard', '6.59' ), $wanted,
            "726 judge: $label is " . ( $wanted ? 'this checkout dist at this version' : 'not this checkout dist, however honest its META' ) );
    }
}

# ---- road 2: a built tarball, read back out of the archive ----
if ( my $tarball = $ENV{DD_726_TARBALL} ) {
    my $tar = Archive::Tar->new;
    my $read = $tar->read($tarball);
    my @files = $read ? $tar->get_files : ();
    my %entry; my @tops;
    for my $file (@files) {
        my $name = $file->full_path;
        $name =~ s{\A\./}{};
        my ($top) = split m{/}, $name;
        push @tops, $top if defined $top && $top ne '';
        $name =~ s{\A[^/]+/}{};
        $entry{$name} = $file;
    }
    ok( $read && @files > 100 && $entry{'Makefile.PL'} && $entry{'META.json'},
        '726 tarball premise: the supplied archive reads whole as this dist, Makefile.PL and META.json standing among its entries' )
      or diag "tarball=$tarball entries=" . scalar(@files) . " error=" . ( $tar->error // 'none' );
    my $tarball_meta = _judge_meta( 'tarball',
        $entry{'META.json'} ? $entry{'META.json'}->get_content : '',
        $entry{'META.yml'}  ? $entry{'META.yml'}->get_content  : undef );
    my $ini_path = File::Spec->catfile( $ROOT, 'dist.ini' );
    my $ini_root = -f $ini_path ? _parse_dist_ini( _slurp($ini_path) )->[0][1] : '';
    my ($ini_name)    = $ini_root =~ /^\s*name\s*=\s*(\S+)\s*$/m;
    my ($ini_version) = $ini_root =~ /^\s*version\s*=\s*(\S+)\s*$/m;
    ok( defined $ini_name && defined $ini_version
          && _tarball_tied( \@tops, $tarball_meta,
              $entry{'META.yml'} ? $entry{'META.yml'}->get_content : undef,
              $ini_name, $ini_version ),
        '726 tarball tie: one top directory, the exact dist.ini name-version, and META.json and META.yml at that version, so a stale honest or old tarball a glob picked up reds here; a same-version stale archive is the smoke dispatch freshness, never claimed by this pin' )
      or diag "dist.ini=" . ( $ini_name // 'none' ) . '-' . ( $ini_version // 'none' )
          . " tops=[@{[ sort keys %{ { map { $_ => 1 } @tops } } ]}] META version="
          . ( $tarball_meta->{version} // 'absent' );
    my $ini_text = -f $ini_path ? _slurp($ini_path) : '';
    my $shipped_provider = _honest_provider( $ini_text, $ROOT );
    my $provider_rel = defined $shipped_provider
      ? join( '/', split( /::/, $shipped_provider ) ) . '.pm' : '';
    my $provides = ref $tarball_meta->{provides} eq 'HASH' ? $tarball_meta->{provides} : {};
    ok( defined $shipped_provider && $entry{$provider_rel}
          && $entry{$provider_rel}->get_content eq
             _slurp( File::Spec->catfile( $ROOT, split( m{/}, $provider_rel ) ) )
          && !( grep { /\Ainc::/ } keys %$provides ),
        '726 tarball plugin: the exact checkout inc MetaProvider ships byte for byte in the archive, rebuildable and visible, and no inc class is indexed in META provides, so no exclusion and no MetaNoIndex line is needed or demanded' )
      or diag "provider=" . ( $shipped_provider // 'none' ) . " file=$provider_rel shipped="
          . ( $provider_rel && $entry{$provider_rel} ? 1 : 0 )
          . " provides inc=[@{[ grep { /\Ainc::/ } keys %$provides ]}]";
    ok( $entry{'META.yml'},
        '726 tarball: META.yml ships beside META.json, as dist.ini MetaYAML stands, and was judged above rather than assumed' );
    ok( !$entry{'t/1218-issue633-node-census.t'} && $entry{'t/1215-issue628-pagestore-atomic-writer.t'},
        '726 tarball: t/1218 is still excluded while a standing neighbour ships, so the exclusion is the census and not the whole suite' );
    my $home = File::Spec->catdir( $stage, 'tarball' );
    make_path($home);
    my %carrier;
    for my $name (qw(cpanfile Makefile.PL)) {
        $carrier{$name} = $write->( File::Spec->catfile( $home, $name ),
            $entry{$name} ? $entry{$name}->get_content : '' );
    }
    ok( $entry{'cpanfile'}, '726 tarball: cpanfile ships, so its carrier cells judge the shipped file' );
    _judge_carriers( 'tarball', $carrier{'cpanfile'}, $carrier{'Makefile.PL'} );
}
elsif ( $ENV{DD_RELEASE_GATE} ) {
    ok( 0,
        '726 tarball read-back: DD_RELEASE_GATE is set and no DD_726_TARBALL supplied, so the deciding cell reds - no release gate passes without Peter dzil smoke tarball read back here' );
}
else {
    SKIP: {
        skip '726 tarball read-back: no DD_726_TARBALL supplied and no DD_RELEASE_GATE; dzil is a release tool absent on the proof legs, so Peter dzil smoke, a named merge precondition, decides this cell by setting both - a skip is never a pass', 1;
    }
}

# ---- road 1: an unpacked dist, META at the root, no dist.ini ----
# When dist.ini stands this road never runs, however honest a
# root META looks: the checkout cells below judge the provider,
# so a fake or stale generated META bypasses nothing.
if ( -f File::Spec->catfile( $ROOT, 'META.json' )
    && !-f File::Spec->catfile( $ROOT, 'dist.ini' ) )
{
    my $yml = File::Spec->catfile( $ROOT, 'META.yml' );
    _judge_meta( 'unpacked dist',
        _slurp( File::Spec->catfile( $ROOT, 'META.json' ) ),
        -f $yml ? _slurp($yml) : undef );
    ok( !-e File::Spec->catfile( $ROOT, 't', '1218-issue633-node-census.t' ),
        '726 unpacked dist: t/1218 is still excluded from the shipped tree' );
    _judge_carriers( 'unpacked dist',
        File::Spec->catfile( $ROOT, 'cpanfile' ),
        File::Spec->catfile( $ROOT, 'Makefile.PL' ) );
    done_testing();
    exit 0;
}

# ---- road 3: the checkout ----
my $dist_path = File::Spec->catfile( $ROOT, 'dist.ini' );
if ( !-f $dist_path ) {
    plan skip_all => '726: neither a shipped META.json nor a checkout dist.ini stands here; nothing honest to judge, and a skip is never a pass';
}
my $dist = _slurp($dist_path);
my $sections = _parse_dist_ini($dist);
my %section = map { $_->[0] => $_->[1] } @$sections;
my @classes = map { _plugin_class( $_->[0] ) } grep { $_->[0] ne '' } @$sections;

ok( $section{'AutoPrereqs'} && $section{'Prereqs'} && $section{'Prereqs'} =~ /^\s*Dancer2\s*=/m
      && ( grep { $_ eq 'Dist::Zilla::Plugin::MetaJSON' } @classes )
      && ( grep { $_ eq 'Dist::Zilla::Plugin::MetaYAML' } @classes ),
    '726 checkout premise: dist.ini parses whole, MetaJSON and MetaYAML both standing so both META files ship, AutoPrereqs and Prereqs read back' )
  or diag "sections=[@{[ map { $_->[0] } @$sections ]}]";

my $provider = _honest_provider( $dist, $ROOT );
ok( defined $provider,
    '726 provider: the ruled local inc MetaProvider stands in dist.ini in the shape Dist::Zilla really loads, equals and inc class and matching package, returning dynamic_config 1 and shipping unexcluded - never non-core Metadata, a bare unloadable name, or a root or MetaConfig line core Dist::Zilla ignores while META still says 0' )
  or diag 'no honest provider; sections=[' . join( ', ', map { $_->[0] } @$sections ) . ']';

ok( !( grep { /\A(?:Dist::Zilla::Plugin::)?(?:OSPrereqs|DynamicPrereqs|MakeMaker)\z/ } @classes ),
    '726 boundaries: no OSPrereqs, DynamicPrereqs or generated MakeMaker section in short or full-class form, so the hand Makefile.PL is never replaced and no fatal or no-op release plugin stands (MakeMaker::Runner is not MakeMaker)' )
  or diag "classes=[@classes]";

my @skips = ( $section{'AutoPrereqs'} // '' ) =~ /^\s*skip\s*=\s*(.+?)\s*$/mg;
my @standing = ( $section{'Prereqs'} // '' ) =~ /^\s*([A-Za-z][\w:]*)\s*=/mg;
my $skipped = sub { my ($m) = @_; return grep { $m =~ /$_/ } @skips };
ok( $skipped->('Win32::API') && $skipped->('Win32API::File')
      && @standing >= 5 && !( grep { $skipped->($_) } @standing ),
    '726 control: AutoPrereqs still skips both Windows modules by patterns that really match them and swallow no standing prereq, so the lib require never lands unconditional in META' )
  or diag "skips=[@skips] standing=[@standing]";
ok( !@{ _unconditional_win32($sections) },
    '726 control: dist.ini declares neither Windows module unconditional in any Prereqs section, any phase, leading whitespace included' );

ok( $dist =~ /exclude_match = \^t\/1218-issue633-node-census\\\.t\$/
      && _slurp( File::Spec->catfile( $ROOT, 'MANIFEST.SKIP' ) ) =~ /^\^t\/1218-issue633-node-census\\\.t\$$/m,
    '726 exclusion: both packaging routes still exclude t/1218, dist.ini GatherDir and MANIFEST.SKIP alike' );

_judge_carriers( 'checkout',
    File::Spec->catfile( $ROOT, 'cpanfile' ),
    File::Spec->catfile( $ROOT, 'Makefile.PL' ) );

done_testing();

__END__

=head1 NAME

t/1259-issue726-dynamic-config-meta.t - shipped META dynamic_config honesty

=head1 PURPOSE

Pins issue 726: the shipped META must say dynamic_config 1,
because runtime prereqs are OS-conditional, while neither
MSWin32-only module lands unconditional and both carriers and
the hand build stand unchanged in effect.

=head1 WHY IT EXISTS

Core Dist::Zilla hard-codes dynamic_config 0, so the obvious
dist.ini line is a vacuous green: the file looks fixed and the
tarball still lies to a META-static installer, which would miss
Win32::API and Win32API::File on Windows. A pin that reads the
line instead of the provider, or the provider instead of the
tarball, repeats that fault.

=head1 WHEN TO USE

Run it when dist.ini, a metadata plugin, the carriers or the
packaging exclusions change, and at the release gate with
DD_726_TARBALL set to the dzil smoke tarball.

=head1 HOW TO USE

    prove -lv t/1259-issue726-dynamic-config-meta.t
    DD_726_TARBALL=Developer-Dashboard-6.59.tar.gz prove -lv t/1259-issue726-dynamic-config-meta.t

dzil is not run by prove: it is a release tool with author
plugins, absent on the proof legs. Peter's dzil smoke with
DD_726_TARBALL set is a named merge precondition for 726, and
the pin binds it: with DD_RELEASE_GATE=1 and no tarball the
deciding cell reds, never skip-greens, so no release gate
passes without the smoke. An ordinary checkout run skips by
name; a skip is never a pass. The tarball cells decide plugin
reality, which no text judge can: an unreachable, syntax-broken
or string-only plugin builds no tarball saying 1. In an
unpacked dist, META at the root with no dist.ini beside it, the
META is judged directly; when dist.ini stands a root META
bypasses nothing and the checkout cells always judge the
provider. Exactly one dynamic_config claim may stand, and the
carriers are refused a Windows module in any phase on linux or
darwin, configure and test included. The provider judge
accepts the ruled shape only, a local inc MetaProvider whose
metadata returns the literal 1, resolved as Dist::Zilla
resolves it: the CWD, never inc/, is on the path, so the
section is [=inc::Name] beside inc/Name.pm with the matching
package, and a bare [=DynamicMeta] is staged red so judge and
loader cannot drift again. Non-core Metadata is ruled out and
no release machine provisions it. The plugin ships in the
tarball, unexcluded and unindexed in provides, no MetaNoIndex
line demanded, and the tarball cells read the exact checkout
file back. Another honest mechanism wants the judge widened in
the same pass, with its vacuous shapes staged beside it. The dist.ini
parser is Config::INI::Reader itself, comments and indented or
trailing-comment headers included, and the tarball is tied to
the checkout by exact dist.ini name-version in its single top
directory and both META versions. A same-version stale tarball
with the identical shipped inc plugin cannot be closed by any
pin, and this pin does not claim to: freshness is Ryan's Peter dispatch
verbatim - clean checkout at the exact named head, empty output
directory with no pre-existing tarball, dzil build must exit 0
or the gate stops, never a fallback to any existing archive,
DD_RELEASE_GATE=1 and DD_726_TARBALL set to the archive that
build just produced by its exact path, never a glob, then t/1259
in that checkout.

=head1 WHAT USES IT

The issue 726 branch proof and the release smoke, beside the
issue 628 declaration cells whose carrier technique it reuses
and whose named dynamic_config residual this file closes.

=head1 EXAMPLES

A root dynamic_config line added to dist.ini: the judge cells
show that spelling is no provider and the checkout cell reds.
A local inc MetaProvider returning 1, then a dzil build: the
checkout greens, and the tarball cells read dynamic_config 1
back out of META.json and META.yml with t/1218 still excluded.

=cut
