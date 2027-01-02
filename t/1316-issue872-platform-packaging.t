# t/1316-issue872-platform-packaging.t
#
# Issue 872: Platform/packaging defects from Tim's 588 group 13,
# mapped against master ddab0eae by Ruth's investigation
# (~/workspace/d2/ruth/872-investigation-ddab0eae.md) and ruled in
# in full by Ryan on 2 Jan 2027. Finding 49 (github.mf, tarball
# tests) is carved out to issue 873 and is NOT pinned here.
#
# Seat 1 - IO::Socket::SSL is used at compile time by the serving
# module (Web/Server.pm:15, in the module that also serves plain
# HTTP) and declared on no dependency surface. Cells A2-A4 hold:
# every declaration surface the tree ships (Makefile.PL
# PREREQ_PM, cpanfile, dist.ini [Prereqs]) names it. Cell A1 is
# the premise: the compile-time use stands in the source, so the
# declaration is load-bearing, not decorative.
#
# Seat 2 - the openssl binary is a hard runtime dependency
# (certificate generation, profile verify, doctor's expiry read)
# that nothing declares and nothing checks for. Cells C2-C4 hold
# the failure must name the missing tool deliberately: with no
# openssl on PATH, doctor reports the missing binary as the
# problem (never that a valid certificate "could not be
# parsed"), and the Server profile check names openssl in the
# product's own words - today its death mentions openssl only
# because the interpreter's "Can't exec" warning leaks into the
# captured stderr, which is an accident, not a check.
#
# Seat 3 - Mac::FSEvents, the macOS watcher backend's module
# (Watch.pm:409), is declared on no surface. Cells A5-A7 hold
# the same three surfaces name it; the cpanfile's own Win32::API
# conditional (issue 628) is the shape a platform declaration
# already takes in this tree.
#
# Seat 4 - install.ps1's Jenkins-node route pins Strawberry
# Perl 5.38.2.2 against the product's 5.40.0 floor. Cells B2-B3
# hold: the pinned build is never below the floor the three
# floor surfaces declare, and the MSI name stays the pinned
# build's own. Cell B1 is the premise: the three floor surfaces
# agree with each other.
#
# Seat 5 - doctor certificate edges (Doctor.pm
# _ssl_certificate_issues), staged exactly as probed in the map:
# (a) an enddate openssl printed with exit 0 but the parser
# cannot read returns NO issue today - silence from a checker
# that could not look. Cells D6-D7 hold it reports cannot-look
# (severity unknown), like its own nonzero-exit sibling shape.
# CONFLICT NAMED: t/176's AC-8 pins the present silence as
# deliberate ("raises nothing rather than crashing", by a
# typeglob override no real openssl output can reach). This
# seat, ruled in on the 872 map after that decision, supersedes
# AC-8's expectation for the real staging (a fake openssl
# exiting 0); AC-8 must be re-trued when the fix lands, and the
# attacker and Ryan are told in the delivery report.
# (b) a certificate expired less than a day ago computes
# int((not_after - now)/86400) = 0 and is reported as a warning,
# "expires in 0 day(s)" - the failure severity is unreachable
# for the first 24 hours of expiry. Cells D1-D3 hold severity
# failure with expired wording at 12 hours past expiry; D4-D5
# are the boundary controls standing green today (12 hours
# before expiry warns, 25 hours after fails).
#
# PR 912 fix round (reviewer premises judged standing,
# 2 Jan 2027): A7 is re-shaped to the true dist.ini contract
# - Mac::FSEvents declared in a darwin OSPrereqs section and
# not in the unconditional [Prereqs] (Gitar) - and the
# openssl availability check mirrors t/176's extension-aware
# helper so openssl.exe reads present on Windows (HeyDeer).
# A7 reds at the implementation head until the dist.ini fix
# lands in this round; that is the pins-first order, not a
# regression.
#
# Correction round five (Sana's delta4 re-attack, FAULTS 2):
# the installer variable names match case-insensitively, as
# PowerShell reads them, last-wins over the merged stream;
# and the darwin fakes fake the platform whole - $^O and a
# shadowed Config carrying darwin osname and archname - so a
# declaration keyed on $Config{osname} is judged on darwin on
# the MYMETA arm and the cpanfile arm alike.
#
# Correction round four (Sana's delta3 re-attack, FAULTS 2;
# Ryan's ruling): both faults were red-while-true. The
# PREREQ_PM cells judge the generated MYMETA runtime
# requires (generated in a scratch copy, plus a darwin-OS
# generation for the platform module), because the block
# eval ran in the test's scope and one variable-valued entry
# poisoned literal declarations beside it. The installer
# whole-literal rule now also accepts a double-quoted
# literal with no $ and no backtick, and a parenthesised
# single literal - the spellings PowerShell reads as the
# same string; expressions beyond those stay red.
#
# Correction round three (Sana's delta2 re-attack, FAULTS 4;
# Ryan's ruling): the Perl-side judges stop repairing text
# and judge the parsed surface - the PREREQ_PM block is
# evaluated as the hash literal MakeMaker reads, and the
# cpanfile is loaded with Module::CPANfile and judged on its
# runtime phase (A6 in a child with $^O set to darwin, the
# platform the declaration is for) - so the comment, phase
# and brace family closes by construction. The installer
# judge stays text-side in the delta2 bounded shapes: lines
# cut from the first # outside a string, and only a
# whole-literal assignment judges, so an expression reds
# instead of being misread. Her two notes stand as judged,
# not corrections: the POD staging is out of family (the
# file is unreadable, not divergently read - and the parsed
# PREREQ_PM judge now dies on it exactly as Makefile.PL
# does), and double-quoted keys stay spelling-bound to the
# surface's idiom.
#
# Correction round two (Sana's delta re-attack, FAULTS 3,
# 2 Jan 2027): the same family one level deeper - the cells
# judged text where the interpreter reads structure. The
# PREREQ_PM strip now cuts from the first # on EVERY line
# (a trailing comment naming both modules greened A2/A5);
# the cpanfile cells exclude phase blocks structurally by
# brace tracking (an unindented requires inside an on-block
# greened A3); the installer strip now removes PowerShell
# block comments as well as line comments (a <# ... #> span
# carrying good pins greened B2/B3). Ground truth in each
# case is the surface the installer actually reads: the
# generated MYMETA, the CPANfile runtime phase, the
# effective assignments.
#
# Correction round (Sana's pin attack, FAULTS 6, 2 Jan 2027):
# F1 comment lines are stripped from the PREREQ_PM block
# before matching. F2 the cpanfile cells judge only top-level
# runtime-phase requires lines, never phase-block bodies. F3
# the installer cells judge the effective assignment - comment
# lines stripped, last assignment wins. F4 seat 2 gains the
# present-but-unrunnable staging (C5-C8): an executable file
# whose interpreter does not exist, where a presence-only
# check passes and both defect shapes reproduce. F5 seat 5(b)
# gains the exact enddate instant (D8-D10). F6, ruled in by
# Ryan as the same validity boundary on the same check: the
# not-yet-valid certificate (D11-D13). The D14 premise, from
# Sana's adopted softness, proves the fake openssl answers
# before D6-D7 judge its output.
#
# Doctor staging follows t/176: a tempdir home, chdir into it
# (the registry binds to the CWD's deepest layer), real
# certificates from the openssl CLI with an explicit -config,
# verdicts through Doctor->run with an injected now. Packaging
# cells read the tree's own files; their verdicts are the
# files' contents, nothing executed.
#
# HOW TO USE: prove -Iblib/lib -Iblib/arch t/1316-issue872-platform-packaging.t

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir tempfile);
use FindBin ();
use Test::More;
use version ();

use lib 'lib';

my $repo = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, '..' ) );

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or die "$path: $!";
    local $/;
    my $text = <$fh>;
    close $fh;
    return $text // '';
}

# ------------------------------------------------------------------
# Part A - declaration surfaces (seats 1 and 3)
# ------------------------------------------------------------------
my $server_pm = slurp( File::Spec->catfile( $repo, 'lib', 'Developer', 'Dashboard', 'Web', 'Server.pm' ) );
like( $server_pm, qr/^use IO::Socket::SSL \(\);/m,
    'A1 premise: Web::Server compiles IO::Socket::SSL unconditionally' );

my $makefile = slurp( File::Spec->catfile( $repo, 'Makefile.PL' ) );
# Round four (Ryan's ruling on Sana's delta3 attack): the
# PREREQ_PM cells judge the GENERATED MYMETA runtime
# requires - the surface installers read, and the attack's
# ground truth in every round. Round three's block eval ran
# in the test's scope, so one variable-valued entry (an
# ordinary Makefile.PL idiom) poisoned the whole block and
# red literal declarations standing beside it; generating
# MYMETA runs Makefile.PL in its own scope, so the scope
# divergence closes by construction. The tree is copied to a
# scratch directory and Makefile.PL runs there, never in the
# checkout under test. A5 also reads a second generation
# with the platform faked to darwin, the platform the module
# is for, so a platform-conditional declaration is judged
# where its own platform's installer reads it.
# Round five (Sana's delta4 attack): the darwin fakes fake
# the platform WHOLE - $^O and Config alike. A declaration
# keyed on $Config{osname} (Makefile.PL's own idiom) was
# judged on the build machine's platform because the fakes
# set only $^O while Config still answered linux. The shadow
# below copies the running perl's Config.pm and
# Config_heavy.pl with osname and archname set to darwin
# values - the honest stand-in for a darwin perl's Config,
# as the attack's ground-truth staging proved - and the
# darwin generations run with it first in @INC.
my $darwin_shadow;
sub _darwin_shadow_inc {
    return $darwin_shadow if defined $darwin_shadow;
    require Config;
    my $dir = tempdir( CLEANUP => 1 );
    my @files = (
        [ $INC{'Config.pm'}, 'Config.pm' ],
        [ File::Spec->catfile( $Config::Config{archlibexp}, 'Config_heavy.pl' ), 'Config_heavy.pl' ],
    );
    for my $pair (@files) {
        my ( $src, $name ) = @$pair;
        my $text = slurp($src);
        $text =~ s/osname\s*=>\s*'[^']*'/osname => 'darwin'/;
        $text =~ s/archname\s*=>\s*'[^']*'/archname => 'darwin-thread-multi-2level'/;
        $text =~ s/^osname='[^']*'/osname='darwin'/m;
        $text =~ s/^archname='[^']*'/archname='darwin-thread-multi-2level'/m;
        my $out = File::Spec->catfile( $dir, $name );
        open my $fh, '>', $out or die "$out: $!";
        print {$fh} $text;
        close $fh or die $!;
    }
    return $darwin_shadow = $dir;
}
sub _mymeta_runtime_requires {
    my ($darwin) = @_;
    require File::Find;
    require File::Copy;
    require JSON::PP;
    my $tmp = tempdir( CLEANUP => 1 );
    my $copied = eval {
        File::Find::find( {
            no_chdir => 1,
            wanted   => sub {
                my $path = $File::Find::name;
                my $rel  = File::Spec->abs2rel( $path, $repo );
                return if $rel eq '.';
                my @parts = File::Spec->splitdir($rel);
                if ( -d $path ) {
                    return $File::Find::prune = 1
                      if $parts[0] eq '.git' || $parts[0] eq 'blib';
                    make_path( File::Spec->catfile( $tmp, $rel ) );
                    return;
                }
                return if $rel =~ /\A(?:Makefile|MYMETA\.(?:json|yml)|pm_to_blib)\z/;
                File::Copy::copy( $path, File::Spec->catfile( $tmp, $rel ) )
                  or die "copy $rel: $!";
            },
        }, $repo );
        1;
    };
    return {} if !$copied;
    my ( $rfh, $runner ) = tempfile( 't1316-mm-XXXXXXXX', SUFFIX => '.pl', TMPDIR => 1, UNLINK => 1 );
    print {$rfh} <<'EOF';
use strict;
use warnings;
my ( $dir, $darwin ) = @ARGV;
$^O = 'darwin' if $darwin;
chdir $dir or die $!;
local @ARGV = ();
do './Makefile.PL';
die $@ if $@;
EOF
    close $rfh or return {};
    my $rc = do {
        local $ENV{PERL_MM_USE_DEFAULT} = 1;
        $darwin
          ? system( $^X, '-I', _darwin_shadow_inc(), $runner, $tmp, 1 )
          : system( $^X, $runner, $tmp, 0 );
    };
    return {} if $rc != 0;
    my $json_path = File::Spec->catfile( $tmp, 'MYMETA.json' );
    return {} if !-f $json_path;
    my $meta = eval { JSON::PP->new->decode( slurp($json_path) ) };
    return {} if ref $meta ne 'HASH';
    my $req = $meta->{prereqs}{runtime}{requires};
    return ref $req eq 'HASH' ? $req : {};
}
my $mymeta_host   = _mymeta_runtime_requires(0);
my $mymeta_darwin = _mymeta_runtime_requires(1);
ok( exists $mymeta_host->{'IO::Socket::SSL'},
    'A2: Makefile.PL PREREQ_PM declares IO::Socket::SSL' );

my $cpanfile = slurp( File::Spec->catfile( $repo, 'cpanfile' ) );
# The cpanfile is loaded with Module::CPANfile - the parser
# every CPAN installer runs - and the cells judge the
# runtime phase's requirements directly, so phase blocks,
# comments and brace placement are read exactly as the
# interpreter reads them, by construction.
require Module::CPANfile;
my $cpan_obj = Module::CPANfile->load( File::Spec->catfile( $repo, 'cpanfile' ) );
my $cpan_runtime = $cpan_obj->prereqs->requirements_for( 'runtime', 'requires' );
ok( defined $cpan_runtime->requirements_for_module('IO::Socket::SSL'),
    'A3: cpanfile declares IO::Socket::SSL' );

my $distini = slurp( File::Spec->catfile( $repo, 'dist.ini' ) );
my ($dist_prereqs) = $distini =~ /\[Prereqs\]\n(.*?)\n\n/s;
$dist_prereqs //= '';
like( $dist_prereqs, qr/^IO::Socket::SSL\s*=/m,
    'A4: dist.ini [Prereqs] declares IO::Socket::SSL' );

ok( exists $mymeta_host->{'Mac::FSEvents'} || exists $mymeta_darwin->{'Mac::FSEvents'},
    'A5: Makefile.PL PREREQ_PM declares Mac::FSEvents' );
# A6 judges the declaration as a macOS install reads it: the
# tree's own shape declares the module under a $^O eq 'darwin'
# conditional, which a load on this host never evaluates - so
# the load runs in a child with $^O set to darwin first, and
# the runtime phase is judged there.
my $cpan_darwin = do {
    require Capture::Tiny;
    my ( $hfh, $helper ) = tempfile( 't1316-cpan-XXXXXXXX', SUFFIX => '.pl', TMPDIR => 1, UNLINK => 1 );
    print {$hfh} <<'EOF';
use strict;
use warnings;
$^O = 'darwin';
require Module::CPANfile;
my ( $file, $mod ) = @ARGV;
my $f = Module::CPANfile->load($file);
my $r = $f->prereqs->requirements_for( 'runtime', 'requires' );
print defined $r->requirements_for_module($mod) ? "1\n" : "0\n";
EOF
    close $hfh or die $!;
    my ($out) = Capture::Tiny::capture(
        sub { system( $^X, '-I', _darwin_shadow_inc(), $helper, File::Spec->catfile( $repo, 'cpanfile' ), 'Mac::FSEvents' ) } );
    ( $out // '' ) =~ /^1/m ? 1 : 0;
};
ok( $cpan_darwin, 'A6: cpanfile declares Mac::FSEvents' );
# PR 912 fix round (Gitar's premise, judged standing): the
# declaration must be darwin-scoped in dist.ini too - an
# unconditional [Prereqs] entry makes a dzil-built release
# require the macOS-only module on every platform. A7 judges
# the true contract: declared in a darwin OSPrereqs section,
# and NOT in the unconditional [Prereqs].
my ($dist_os_darwin) = $distini =~ /\[OSPrereqs\s*\/\s*darwin\]\s*\n(.*?)(?:\n\[|\z)/s;
$dist_os_darwin //= '';
ok( $dist_os_darwin =~ /^Mac::FSEvents\s*=/m && $dist_prereqs !~ /^Mac::FSEvents\s*=/m,
    'A7: dist.ini declares Mac::FSEvents for darwin only (OSPrereqs), not for every platform' );

# PR 912 (Gitar, on vehicle PR 924): the declaration for the
# module this file loads must stand on all three surfaces -
# Makefile.PL TEST_REQUIRES and the cpanfile test phase
# carry it, and dist.ini [Prereqs / TestRequires] is judged
# here so the dzil surface cannot silently drop it.
my ($dist_testreq) = $distini =~ /\[Prereqs\s*\/\s*TestRequires\]\s*\n(.*?)(?:\n\[|\z)/s;
$dist_testreq //= '';
like( $dist_testreq, qr/^Module::CPANfile\s*=/m,
    'A8: dist.ini [Prereqs / TestRequires] declares Module::CPANfile' );

# ------------------------------------------------------------------
# Part B - the Strawberry pin against the floor (seat 4)
# ------------------------------------------------------------------
my ($floor_mk)  = $makefile =~ /MIN_PERL_VERSION\s*=>\s*'([0-9.]+)'/;
my ($floor_cp)  = $cpanfile =~ /requires\s+'perl',\s*'([0-9.]+)'/;
my ($floor_di)  = $dist_prereqs =~ /^perl\s*=\s*([0-9.]+)/m;
ok( defined $floor_mk && defined $floor_cp && defined $floor_di
      && $floor_mk eq $floor_cp && $floor_cp eq $floor_di,
    'B1 premise: the three floor surfaces agree on the Perl floor' );

my $install_ps1 = slurp( File::Spec->catfile( $repo, 'install.ps1' ) );
# Seat 4 stays text-side (no PowerShell on the seat), in the
# bounded shapes of Sana's delta2 faults 3 and 4: block
# comments stripped; every line cut from the first # outside
# a string, so a trailing comment assignment cannot win the
# last match; and only an assignment whose whole right-hand
# side is one quoted literal judges, so an expression reds
# instead of being misread through its first literal.
my $ps1_nc = $install_ps1;
$ps1_nc =~ s/<#.*?#>/ /sg;
$ps1_nc = join "\n", map {
    my $line = $_;
    my ( $in_s, $in_d, $cut ) = ( 0, 0, length $line );
    my @ch = split //, $line;
    for my $i ( 0 .. $#ch ) {
        my $c = $ch[$i];
        if ( $in_s ) { $in_s = 0 if $c eq q{'} && ( $ch[ $i + 1 ] // '' ) ne q{'}; }
        elsif ( $in_d ) { $in_d = 0 if $c eq q{"} && $ch[ $i - 1 ] ne q{`}; }
        elsif ( $c eq q{'} ) { $in_s = 1; }
        elsif ( $c eq q{"} ) { $in_d = 1; }
        elsif ( $c eq q{#} ) { $cut = $i; last; }
        if ( $in_s && $c eq q{'} && ( $ch[ $i + 1 ] // '' ) eq q{'} ) { next; }
    }
    substr( $line, 0, $cut );
} split /\n/, $ps1_nc;
# Round four, fault 2: the whole-literal rule also accepts
# the spellings PowerShell reads as exactly the same string -
# a double-quoted literal carrying no $ and no backtick, and
# a parenthesised single literal. Expressions beyond those
# stay red, as ruled.
my $whole_lit = qr/(?:'([^']*)'|"([^"$`]*)"|\(\s*'([^']*)'\s*\)|\(\s*"([^"$`]*)"\s*\))/;
my ( $pin_build, $pin_msi );
# Round five, fault 1: PowerShell variable names are
# case-insensitive, so the assignment patterns match the two
# names case-insensitively and last-wins runs over the
# merged stream of every spelling.
while ( $ps1_nc =~ /^\s*\$JenkinsStrawberryBuild\s*=\s*$whole_lit\s*;?\s*$/mgi ) {
    $pin_build = $1 // $2 // $3 // $4;
}
while ( $ps1_nc =~ /^\s*\$JenkinsStrawberryMsiName\s*=\s*$whole_lit\s*;?\s*$/mgi ) {
    $pin_msi = $1 // $2 // $3 // $4;
}
ok( defined $pin_build && defined $floor_mk
      && eval { version->parse($pin_build) >= version->parse($floor_mk) },
    'B2: the Jenkins-node Strawberry pin is not below the product floor' );
ok( defined $pin_build && defined $pin_msi && index( $pin_msi, $pin_build ) >= 0,
    'B3 control: the pinned MSI name is the pinned build\'s own' );

# ------------------------------------------------------------------
# Parts C and D - doctor and the openssl binary (seats 2 and 5)
# ------------------------------------------------------------------
# PR 912 fix round (HeyDeer's premise 4, judged standing):
# the availability check mirrors t/176's extension-aware
# helper - on Windows a command is found under its PATHEXT
# extensions and existence suffices, so openssl.exe present
# no longer reads absent and skips the whole block.
# Whether an extensionless shell-script fake placed on PATH
# can execute as a command here. On native Windows it
# cannot, so the staged-fake cells skip there rather than
# recording false failures (HeyDeer, PR 924 and PR 925).
my $SH_FAKE_RUNS;
sub _sh_fake_executable {
    return $SH_FAKE_RUNS if defined $SH_FAKE_RUNS;
    my $dir  = tempdir( CLEANUP => 1 );
    my $fake = File::Spec->catfile( $dir, 'openssl' );
    open my $fh, '>', $fake or return ( $SH_FAKE_RUNS = 0 );
    print {$fh} "#!/bin/sh\necho sh-fake-probe\n" or return ( $SH_FAKE_RUNS = 0 );
    close $fh or return ( $SH_FAKE_RUNS = 0 );
    chmod 0755, $fake or return ( $SH_FAKE_RUNS = 0 );
    require Capture::Tiny;
    my ( $out, undef, $exit ) = do {
        local $ENV{PATH} = $dir;
        Capture::Tiny::capture( sub { system('openssl') } );
    };
    return ( $SH_FAKE_RUNS = ( $exit == 0 && ( $out // '' ) =~ /sh-fake-probe/ ) ? 1 : 0 );
}

sub _command_available {
    my ($name) = @_;
    my @extensions = $^O eq 'MSWin32'
      ? split( /;/, $ENV{PATHEXT} || '.EXE;.BAT;.CMD' )
      : ('');
    for my $directory ( File::Spec->path ) {
        for my $extension (@extensions) {
            my $candidate = File::Spec->catfile( $directory, $name . $extension );
            return 1 if -f $candidate && ( $^O eq 'MSWin32' || -x $candidate );
        }
    }
    return 0;
}

SKIP: {
    skip 'openssl CLI is required to stage doctor certificate fixtures', 22
      if !_command_available('openssl');

    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::Doctor;
    require Developer::Dashboard::Web::Server;

    my $home = tempdir( CLEANUP => 1 );
    chdir $home or die "Unable to chdir to $home: $!";
    my $cert_dir  = File::Spec->catdir( $home, '.developer-dashboard', 'certs' );
    make_path($cert_dir);
    my $cert_file = File::Spec->catfile( $cert_dir, 'server.crt' );
    my $key_file  = File::Spec->catfile( $cert_dir, 'server.key' );

    my ( undef, $openssl_config ) = tempfile( 'dd-t1316-XXXXXX', SUFFIX => '.cnf', UNLINK => 1 );
    open my $cfg_fh, '>', $openssl_config or die $!;
    print {$cfg_fh} "[req]\ndistinguished_name = req_distinguished_name\n\n[req_distinguished_name]\n";
    close $cfg_fh or die $!;

    my $make_cert = sub {
        my ($days) = @_;
        my ( $stdout, $stderr, $exit );
        require Capture::Tiny;
        ( $stdout, $stderr, $exit ) = Capture::Tiny::capture(
            sub {
                system( 'openssl', 'req', '-x509', '-newkey', 'rsa:2048',
                    '-keyout', $key_file, '-out', $cert_file,
                    '-days', $days, '-nodes', '-subj', '/CN=localhost',
                    '-config', $openssl_config );
            }
        );
        die "openssl failed generating a $days-day certificate (exit $exit): $stderr"
          if $exit != 0;
    };

    my $paths  = Developer::Dashboard::PathRegistry->new( home => $home );
    my $doctor = Developer::Dashboard::Doctor->new( paths => $paths );
    my $cert_issues = sub {
        my ($report) = @_;
        return grep { ( $_->{kind} || '' ) =~ /certificate/i } @{ $report->{issues} || [] };
    };
    my $end_epoch = sub {
        my ($out) = Capture::Tiny::capture(
            sub { system( 'openssl', 'x509', '-in', $cert_file, '-noout', '-enddate' ) } );
        return Developer::Dashboard::Doctor::_ssl_parse_enddate($out);
    };

    # C1 premise: the certificate check exists and speaks inside
    # its window (the t/176 existence probe's shape).
    $make_cert->(10);
    my @probe = $cert_issues->( $doctor->run( fix => 0, now => time ) );
    is( scalar @probe, 1, 'C1 premise: the doctor certificate check exists and warns inside its window' );

    # Seat 2: no openssl binary anywhere on PATH.
    {
        local $ENV{PATH} = '/nonexistent-t1316';
        my $report = $doctor->run( fix => 0, now => time );
        my @all = @{ $report->{issues} || [] };
        my @naming = grep {
            ( $_->{detail} || '' ) =~ /openssl/i
              && ( $_->{detail} || '' ) =~ /missing|not found|unavailable|required/i
        } @all;
        ok( scalar @naming >= 1,
            'C2: doctor names the missing openssl binary as the problem' );
        my @blaming = grep { ( $_->{detail} || '' ) =~ /could not be parsed/i }
          $cert_issues->($report);
        is( scalar @blaming, 0,
            'C3: doctor does not blame a valid certificate for the missing binary' );

        my $err = do {
            local $@;
            eval { Developer::Dashboard::Web::Server::_ssl_cert_has_expected_profile($cert_file); 1 }
              ? '' : $@;
        };
        ok( $err =~ /openssl/i && $err !~ /Can't exec/,
            'C4: the Server profile check names openssl in its own words when the binary is missing, not only through the interpreter exec warning' );
    }

    # Seat 2, second staging (Sana fault 4): a present-but-
    # unrunnable openssl - an executable file whose interpreter
    # does not exist. A presence-only check passes it, and both
    # defect shapes reproduce whole: the certificate blamed and
    # the exec warning. The binary must be named as the problem
    # on both roads here too.
    my $badbin = File::Spec->catdir( $home, 'badbin' );
    make_path($badbin);
    my $badssl = File::Spec->catfile( $badbin, 'openssl' );
    open my $bf, '>', $badssl or die $!;
    print {$bf} "#!/nonexistent-t1316/interp\nexit 0\n";
    close $bf or die $!;
    chmod 0755, $badssl or die $!;
    ok( -f $badssl && -x $badssl,
        'C5 premise: the staged openssl is present and executable, but its interpreter does not exist' );
    {
        local $ENV{PATH} = $badbin;
        my $report = $doctor->run( fix => 0, now => time );
        my @all = @{ $report->{issues} || [] };
        my @naming = grep {
            ( $_->{detail} || '' ) =~ /openssl/i
              && ( $_->{detail} || '' ) =~ /missing|not found|unavailable|required|could not be run|cannot run/i
        } @all;
        ok( scalar @naming >= 1,
            'C6: with an unrunnable openssl, doctor names the binary as the problem' );
        my @blaming = grep { ( $_->{detail} || '' ) =~ /could not be parsed/i }
          $cert_issues->($report);
        is( scalar @blaming, 0,
            'C7: with an unrunnable openssl, doctor does not blame the valid certificate' );
        my $err = do {
            local $@;
            eval { Developer::Dashboard::Web::Server::_ssl_cert_has_expected_profile($cert_file); 1 }
              ? '' : $@;
        };
        ok( $err =~ /openssl/i && $err !~ /Can't exec/,
            'C8: with an unrunnable openssl, the Server profile check names it in its own words, not through the exec warning' );
    }

    # Seat 5(b): the first 24 hours of expiry.
    $make_cert->(1);
    my $end = $end_epoch->();
    my @half_day = $cert_issues->( $doctor->run( fix => 0, now => $end + 12 * 3600 ) );
    is( scalar @half_day, 1, 'D1: a certificate 12 hours past expiry raises exactly one issue' );
    is( ( $half_day[0]->{severity} || '' ), 'failure',
        'D2: a certificate 12 hours past expiry is a FAILURE, not a warning' );
    like( ( $half_day[0]->{detail} || '' ), qr/expired/i,
        'D3: the 12-hours-past report says the certificate expired' );
    my @before = $cert_issues->( $doctor->run( fix => 0, now => $end - 12 * 3600 ) );
    is( ( $before[0]->{severity} || '' ), 'warning',
        'D4 control: a certificate 12 hours BEFORE expiry still only warns' );
    my @day = $cert_issues->( $doctor->run( fix => 0, now => $end + 25 * 3600 ) );
    is( ( $day[0]->{severity} || '' ), 'failure',
        'D5 control: a certificate 25 hours past expiry is a failure, as today' );

    # Seat 5(b), the exact instant (Sana fault 5): notAfter is
    # the first invalid moment, so at now == enddate the
    # certificate is expired, not expiring. A fix that judges
    # expiry with a strict comparison passes every other cell
    # and misjudges this one instant.
    my @instant = $cert_issues->( $doctor->run( fix => 0, now => $end ) );
    is( scalar @instant, 1, 'D8: at the enddate instant itself the certificate raises exactly one issue' );
    is( ( $instant[0]->{severity} || '' ), 'failure',
        'D9: at the enddate instant itself the report is a FAILURE' );
    like( ( $instant[0]->{detail} || '' ), qr/expired/i,
        'D10: at the enddate instant itself the report says expired' );

    # Seat 5, the other boundary (Sana fault 6, ruled in by
    # Ryan): a certificate whose validity has not begun. The
    # check reads only the enddate today, so at an instant
    # before notBefore it reports the certificate as merely
    # near expiry - or, far out, nothing at all. Staged with a
    # real 10-day certificate and a now twelve hours before
    # its generation.
    my $gen_start = time;
    $make_cert->(10);
    my @early = $cert_issues->( $doctor->run( fix => 0, now => $gen_start - 12 * 3600 ) );
    is( scalar @early, 1, 'D11: a certificate before its validity begins raises exactly one issue' );
    like( ( $early[0]->{detail} || '' ), qr/not[- ]yet[- ]valid/i,
        'D12: the before-validity report says the certificate is not yet valid' );
    unlike( ( $early[0]->{detail} || '' ), qr/expires in/i,
        'D13: the before-validity report does not call the certificate near expiry' );

    # Seat 5(a): openssl exits 0 with an enddate line the parser
    # cannot read - staged with a fake openssl, real certificate.
    my $fakebin = File::Spec->catdir( $home, 'fakebin' );
    make_path($fakebin);
    my $fake = File::Spec->catfile( $fakebin, 'openssl' );
    open my $ff, '>', $fake or die $!;
    print {$ff} "#!/bin/sh\necho notAfter=Foo 12 00:00:00 2030 GMT\nexit 0\n";
    close $ff or die $!;
    chmod 0755, $fake or die $!;
  SKIP: {
        skip 'staged shell-script fakes cannot execute on this platform', 3
          if !_sh_fake_executable();
    {
        local $ENV{PATH} = $fakebin;
        # Premise (Sana's adopted softness): the staged openssl
        # must actually answer, or the cells below could green
        # through the nonzero-exit sibling road on a filesystem
        # where the fake cannot execute.
        my ( $fake_out, undef, $fake_rc ) = Capture::Tiny::capture(
            sub { system( 'openssl', 'x509', '-enddate' ) } );
        ok( $fake_rc == 0 && ( $fake_out || '' ) =~ /notAfter=Foo/,
            'D14 premise: the staged openssl answers the enddate call with exit 0 and the unreadable line' );
        my @unreadable = $cert_issues->( $doctor->run( fix => 0, now => $end - 1000 ) );
        is( scalar @unreadable, 1,
            'D6: an enddate openssl printed but the parser cannot read raises an issue, not silence' );
        is( ( $unreadable[0]->{severity} || '' ), 'unknown',
            'D7: the unreadable-enddate report is cannot-look (unknown), like the unparseable-file shape' );
    }
    }
}

done_testing;

__END__

=head1 NAME

t/1316-issue872-platform-packaging.t - the five seated issue 872 platform and packaging defects, pinned at their fix contracts

=head1 PURPOSE

Pins the five defects Ryan ruled in from the 872 mapping at master
ddab0eae: IO::Socket::SSL and Mac::FSEvents used but declared on no
dependency surface; the openssl binary required at runtime, declared
nowhere and checked for nowhere, with doctor blaming a valid
certificate when the binary is missing; the Windows Jenkins-node
installer pinning Strawberry Perl 5.38.2.2 below the product's 5.40.0
floor; and two doctor certificate edges - an enddate the parser
cannot read reporting clean, and a certificate in its first 24 hours
of expiry reporting as a 0-day warning instead of a failure.

=head1 WHY IT EXISTS

Each defect fails silently in the direction that costs most: an
install made exactly as documented breaks or quietly degrades, a
checker that cannot look reports the wrong culprit or nothing, and a
test node is built on a Perl the product itself refuses. Only
executable pins at the fix contracts close them.

=head1 WHEN TO USE

On every proof leg. The packaging cells read the tree's own
declaration files and installer; the doctor cells stage real
certificates through the public doctor run, with the openssl CLI the
only external tool, and are named skips where it is absent.

=head1 HOW TO USE

prove -Iblib/lib -Iblib/arch t/1316-issue872-platform-packaging.t

=head1 WHAT USES IT

The branch proof for issue 872 and any later change to the
dependency declarations, the installer pins, or Doctor's
certificate check.

=head1 EXAMPLES

A doctor run with no openssl on PATH and a valid certificate
staged: the report names the missing binary once the seat is
fixed, and blames the certificate's parsing while it is not. A
certificate twelve hours past its enddate: a failure saying
expired once fixed, and a warning saying it expires in 0 days
while it is not.

=head1 EXPECTED STATE

Red on master in exactly the defect cells: the six declaration
cells, the Strawberry pin cell, the six openssl-naming cells
(absent and unrunnable stagings), the two severity cells at
twelve hours past expiry, the two severity cells at the
enddate instant itself, the two not-yet-valid cells, and the
two unreadable-enddate cells - 21 reds of 32. Every premise
and control stands green on master and must stay green: the
compile-time use, the agreeing floors, the MSI name, the
doctor existence probe, the two staging premises, the
issue-count cells at the new boundaries, and the two boundary
controls either side of the expiry edge. The unreadable-enddate
cells contradict t/176's AC-8 expectation, which pins the
present silence as deliberate; Ryan ruled the 872 seat
supersedes, and AC-8 is re-trued in the implementing pass.
All green once the five seats are fixed at full strength.
