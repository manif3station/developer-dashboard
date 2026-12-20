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
# (1) Tarball mode: a META.json standing at the root (an unpacked
#     dist) is judged directly, META.yml beside it.
# (2) DD_726_TARBALL naming a built tarball (Peter's dzil smoke at
#     the gate): its META.json, META.yml, carriers and exclusions
#     are read back out of the archive itself. dzil is not run by
#     prove - it is a release tool with author plugins, absent on
#     the proof legs - so without the variable this cell skips by
#     name. A skip is never a pass; the smoke decides it.
# (3) Checkout mode: what prove can decide without dzil is whether
#     an honest MetaProvider stands at all - non-core [Metadata]
#     carrying dynamic_config = 1, or a local inc plugin whose
#     metadata returns it - judged by one judge that is itself
#     run over staged vacuous and honest shapes first, so a
#     dist.ini-only line reds here too and the judge cannot pass
#     on an empty or commented claim.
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
    for my $seat ( [ runtime => $args{PREREQ_PM} ], [ test => $args{TEST_REQUIRES} ] ) {
        my ( $phase, $reqs ) = @$seat;
        print join( "\t", $phase, 'requires', $_ ), "\n" for sort keys %{ $reqs || {} };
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
              && ( $lin->{runtime}{'Dancer2'} // '' ) eq 'requires',
            "726 carrier premise ($label): $name runs whole at MSWin32, linux and darwin and its standing runtime set is read back, so no cell below judges an empty run" )
          or diag "win=$wexit/$werr linux=$lexit/$lerr darwin=$mexit/$merr";
        ok( ( $win->{runtime}{'Win32::API'} // '' ) eq 'requires'
              && ( $win->{runtime}{'Win32API::File'} // '' ) eq 'requires',
            "726 carrier ($label): $name still requires Win32::API and Win32API::File at runtime on MSWin32, unchanged in effect" )
          or diag "runtime=[@{[ sort keys %{ $win->{runtime} || {} } ]}]";
        ok( !exists $lin->{runtime}{'Win32::API'} && !exists $lin->{runtime}{'Win32API::File'}
              && !exists $mac->{runtime}{'Win32::API'} && !exists $mac->{runtime}{'Win32API::File'},
            "726 carrier control ($label): $name asks for neither Windows module at runtime on linux or darwin" );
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
    if ( defined $yml_text ) {
        my @dynamic = $yml_text =~ /^dynamic_config:\s*'?([0-9]+)'?\s*$/mg;
        ok( $yml_text =~ /^name:\s*Developer-Dashboard\s*$/m
              && @dynamic == 1 && $dynamic[0] eq '1'
              && $yml_text !~ /Win32::API|Win32API::File/,
            "726 META ($label): shipped META.yml is this dist, says dynamic_config 1 exactly once, and names neither Windows module" )
          or diag "dynamic=[@dynamic]";
    }
    return;
}

# ---- the honest-provider judge ----
sub _parse_dist_ini {
    my ($text) = @_;
    my @sections = ( [ '', '' ] );
    for my $line ( split /\r?\n/, $text ) {
        if ( $line =~ /\A\[([^\]]+)\]\s*\z/ ) { push @sections, [ $1, '' ]; next }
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

# An honest provider is [Metadata] with the one dynamic_config
# line at 1, or a section whose class really stands in inc/ as a
# MetaProvider returning dynamic_config 1. The root, [MetaConfig],
# comments, POD and a plugin that returns 0 or nothing are not.
sub _honest_provider {
    my ( $dist_text, $root ) = @_;
    for my $section ( @{ _parse_dist_ini($dist_text) } ) {
        my ( $name, $body ) = @$section;
        next if $name eq '';
        my $class = _plugin_class($name);
        if ( $class eq 'Dist::Zilla::Plugin::Metadata' ) {
            my @dynamic = $body =~ /^dynamic_config\s*=\s*(\S+)\s*$/mg;
            return $class if @dynamic == 1 && $dynamic[0] eq '1';
            next;
        }
        my $path = File::Spec->catfile( $root, 'inc', split( /::/, $class ) ) . '.pm';
        next if !-f $path;
        my $code = _code_only( _slurp($path) );
        next if $code !~ /^\s*package\s+\Q$class\E\s*;/m;
        next if $code !~ /\bwith\b[^;]*Dist::Zilla::Role::MetaProvider/s;
        my $metadata = _sub_body( $code, 'metadata' );
        next if !defined $metadata;
        next if $metadata =~ /dynamic_config['"]?\s*=>\s*'?0'?\b/;
        next if $metadata =~ /\breturn\s*(?:\{\s*\}|undef|\(\s*\))\s*;/;
        return $class
          if $metadata =~ /\breturn\b[^;]*['"]?dynamic_config['"]?\s*=>\s*'?1'?\b/s;
    }
    return undef;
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
package DynamicMeta;
use Moose;
with 'Dist::Zilla::Role::MetaProvider';
sub metadata { return { dynamic_config => 1 } }
1;
PM
    my @shapes = (
        [ 'no provider at all, the master shape', "[MetaJSON]\n", undef, 0 ],
        [ 'a root dynamic_config line', "dynamic_config = 1\n[MetaJSON]\n", undef, 0 ],
        [ 'a MetaConfig dynamic_config line', "[MetaConfig]\ndynamic_config = 1\n", undef, 0 ],
        [ 'Metadata at 0', "[Metadata]\ndynamic_config = 0\n", undef, 0 ],
        [ 'Metadata at 1 then 0', "[Metadata]\ndynamic_config = 1\ndynamic_config = 0\n", undef, 0 ],
        [ 'Metadata commented out', "; [Metadata]\n; dynamic_config = 1\n[MetaJSON]\n", undef, 0 ],
        [ 'Metadata at 1', "[Metadata]\ndynamic_config = 1\n", undef, 1 ],
        [ 'Metadata full class at 1', "[=Dist::Zilla::Plugin::Metadata]\ndynamic_config = 1\n", undef, 1 ],
        [ 'a local section with no inc file', "[=DynamicMeta]\n", undef, 0 ],
        [ 'a local MetaProvider returning 1', "[=DynamicMeta]\n", $honest, 1 ],
        [ 'a local plugin returning 0', "[=DynamicMeta]\n",
            $honest =~ s/=> 1/=> 0/r, 0 ],
        [ 'a local plugin with no MetaProvider role', "[=DynamicMeta]\n",
            $honest =~ s/with 'Dist::Zilla::Role::MetaProvider';//r, 0 ],
        [ 'the claim only in a comment and POD', "[=DynamicMeta]\n",
            "package DynamicMeta;\nuse Moose;\nwith 'Dist::Zilla::Role::MetaProvider';\n"
              . "# sub metadata { return { dynamic_config => 1 } }\nsub metadata { return {} }\n1;\n"
              . "=head1 X\n\nsub metadata { return { dynamic_config => 1 } }\n\n=cut\n", 0 ],
        [ 'the claim after an empty return', "[=DynamicMeta]\n",
            $honest =~ s/sub metadata \{ return/sub metadata { return {}; return/r, 0 ],
        [ 'a package that is not the section class', "[=DynamicMeta]\n",
            $honest =~ s/package DynamicMeta;/package Other;/r, 0 ],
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
}

# ---- road 2: a built tarball, read back out of the archive ----
if ( my $tarball = $ENV{DD_726_TARBALL} ) {
    my $tar = Archive::Tar->new;
    my $read = $tar->read($tarball);
    my @files = $read ? $tar->get_files : ();
    my %entry;
    for my $file (@files) {
        my $name = $file->full_path;
        $name =~ s{\A[^/]+/}{};
        $entry{$name} = $file;
    }
    ok( $read && @files > 100 && $entry{'Makefile.PL'} && $entry{'META.json'},
        '726 tarball premise: the supplied archive reads whole as this dist, Makefile.PL and META.json standing among its entries' )
      or diag "tarball=$tarball entries=" . scalar(@files) . " error=" . ( $tar->error // 'none' );
    _judge_meta( 'tarball',
        $entry{'META.json'} ? $entry{'META.json'}->get_content : '',
        $entry{'META.yml'}  ? $entry{'META.yml'}->get_content  : undef );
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
else {
    SKIP: {
        skip '726 tarball read-back: no DD_726_TARBALL supplied; dzil is a release tool absent on the proof legs, so Peter dzil smoke at the gate decides this cell by setting it - a skip is never a pass', 1;
    }
}

# ---- road 1: an unpacked dist, META at the root ----
if ( -f File::Spec->catfile( $ROOT, 'META.json' ) ) {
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

ok( $section{'AutoPrereqs'} && $section{'Prereqs'} && $section{'Prereqs'} =~ /^Dancer2\s*=/m
      && ( grep { $_ eq 'Dist::Zilla::Plugin::MetaJSON' } @classes )
      && ( grep { $_ eq 'Dist::Zilla::Plugin::MetaYAML' } @classes ),
    '726 checkout premise: dist.ini parses whole, MetaJSON and MetaYAML both standing so both META files ship, AutoPrereqs and Prereqs read back' )
  or diag "sections=[@{[ map { $_->[0] } @$sections ]}]";

my $provider = _honest_provider( $dist, $ROOT );
ok( defined $provider,
    '726 provider: an honest MetaProvider stands in dist.ini - [Metadata] at dynamic_config 1, or a local inc MetaProvider returning it - never a root or MetaConfig line core Dist::Zilla ignores while META still says 0' )
  or diag 'no honest provider; sections=[' . join( ', ', map { $_->[0] } @$sections ) . ']';

ok( !( grep { /\A(?:Dist::Zilla::Plugin::)?(?:OSPrereqs|DynamicPrereqs|MakeMaker)\z/ } @classes ),
    '726 boundaries: no OSPrereqs, DynamicPrereqs or generated MakeMaker section in short or full-class form, so the hand Makefile.PL is never replaced and no fatal or no-op release plugin stands (MakeMaker::Runner is not MakeMaker)' )
  or diag "classes=[@classes]";

my @skips = ( $section{'AutoPrereqs'} // '' ) =~ /^skip\s*=\s*(.+?)\s*$/mg;
my @standing = ( $section{'Prereqs'} // '' ) =~ /^([A-Za-z][\w:]*)\s*=/mg;
my $skipped = sub { my ($m) = @_; return grep { $m =~ /$_/ } @skips };
ok( $skipped->('Win32::API') && $skipped->('Win32API::File')
      && @standing >= 5 && !( grep { $skipped->($_) } @standing ),
    '726 control: AutoPrereqs still skips both Windows modules by patterns that really match them and swallow no standing prereq, so the lib require never lands unconditional in META' )
  or diag "skips=[@skips] standing=[@standing]";
ok( !( grep { _plugin_class( $_->[0] ) eq 'Dist::Zilla::Plugin::Prereqs'
        && $_->[1] =~ /^Win32(?:::API|API::File)\s*=/m } grep { $_->[0] ne '' } @$sections ),
    '726 control: dist.ini declares neither Windows module unconditional in any Prereqs section, any phase' );

ok( $dist =~ /exclude_match = \^t\/1218-issue633-node-census\\\.t\$/
      && _slurp( File::Spec->catfile( $ROOT, 'MANIFEST.SKIP' ) ) =~ /^\^t\/1218-issue633-node-census\\\.t\$$/m,
    '726 exclusion: both packaging routes still exclude t/1218, dist.ini GatherDir and MANIFEST.SKIP alike' );

_judge_carriers( 'checkout',
    File::Spec->catfile( $ROOT, 'cpanfile' ),
    File::Spec->catfile( $ROOT, 'Makefile.PL' ) );

done_testing();

__END__

=head1 NAME

t/1255-issue726-dynamic-config-meta.t - shipped META dynamic_config honesty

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

    prove -lv t/1255-issue726-dynamic-config-meta.t
    DD_726_TARBALL=Developer-Dashboard-6.59.tar.gz prove -lv t/1255-issue726-dynamic-config-meta.t

dzil is not run by prove: it is a release tool with author
plugins, absent on the proof legs. Without DD_726_TARBALL the
tarball read-back skips by name and Peter's dzil smoke at the
gate decides it; a skip is never a pass. In an unpacked dist
the META at the root is judged directly. The provider judge
accepts the ticket's two shapes, non-core Metadata at 1 or a
local inc MetaProvider whose metadata returns the literal 1;
another honest mechanism wants the judge widened in the same
pass, with its vacuous shapes staged beside it.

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
