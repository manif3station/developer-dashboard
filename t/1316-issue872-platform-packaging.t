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
my ($prereq_block) = $makefile =~ /PREREQ_PM\s*=>\s*\{(.*?)\n    \}/s;
$prereq_block //= '';
# Sana fault 1, widened by her delta attack: everything from
# the first # on each line of the block is stripped before
# matching - whole-line comments and trailing comments alike,
# because Perl reads both as comment and no installer ever
# sees the names inside them. Entries carry no # inside
# their quoted names, so the strip cannot eat a real entry.
$prereq_block =~ s/#.*$//mg;
like( $prereq_block, qr/'IO::Socket::SSL'\s*=>/,
    'A2: Makefile.PL PREREQ_PM declares IO::Socket::SSL' );

my $cpanfile = slurp( File::Spec->catfile( $repo, 'cpanfile' ) );
# Sana fault 2, widened by her delta attack: only
# runtime-phase requires lines judge - a declaration inside
# an on 'test' or on 'develop' block never reaches a runtime
# install. Phase blocks are excluded STRUCTURALLY, by
# tracking each on-block's braces, not by column: a requires
# written at column 0 inside a block body is still a
# phase-phase requirement, because a cpanfile is Perl code
# and indentation is only this file's convention.
my $cpan_top = do {
    my @kept;
    my $depth = 0;
    for my $line ( split /^/m, $cpanfile ) {
        if ( !$depth && $line =~ /^\s*on\s+'/ ) {
            $depth = ( $line =~ tr/{// ) - ( $line =~ tr/}// );
            $depth = 0 if $depth < 0;
            next;
        }
        if ($depth) {
            $depth += ( $line =~ tr/{// ) - ( $line =~ tr/}// );
            $depth = 0 if $depth < 0;
            next;
        }
        push @kept, $line if $line =~ /^\s*requires\s/;
    }
    join '', @kept;
};
like( $cpan_top, qr/^\s*requires\s+'IO::Socket::SSL'/m,
    'A3: cpanfile declares IO::Socket::SSL' );

my $distini = slurp( File::Spec->catfile( $repo, 'dist.ini' ) );
my ($dist_prereqs) = $distini =~ /\[Prereqs\]\n(.*?)\n\n/s;
$dist_prereqs //= '';
like( $dist_prereqs, qr/^IO::Socket::SSL\s*=/m,
    'A4: dist.ini [Prereqs] declares IO::Socket::SSL' );

like( $prereq_block, qr/'Mac::FSEvents'\s*=>/,
    'A5: Makefile.PL PREREQ_PM declares Mac::FSEvents' );
like( $cpan_top, qr/^\s*requires\s+'Mac::FSEvents'/m,
    'A6: cpanfile declares Mac::FSEvents' );
like( $dist_prereqs, qr/^Mac::FSEvents\s*=/m,
    'A7: dist.ini [Prereqs] declares Mac::FSEvents' );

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
# Sana fault 3, widened by her delta attack: judge the
# EFFECTIVE assignment - PowerShell block comments (<# ... #>)
# and line comments stripped, and the last assignment wins,
# as PowerShell runs it; a commented pin naming a good build
# must not green the cell while the real assignment stands
# below the floor.
my $ps1_nc = $install_ps1;
$ps1_nc =~ s/<#.*?#>/ /sg;
$ps1_nc =~ s/^\s*#.*$//mg;
my @builds = $ps1_nc =~ /\$JenkinsStrawberryBuild\s*=\s*'([0-9.]+)'/g;
my @msis   = $ps1_nc =~ /\$JenkinsStrawberryMsiName\s*=\s*'([^']+)'/g;
my $pin_build = @builds ? $builds[-1] : undef;
my $pin_msi   = @msis   ? $msis[-1]   : undef;
ok( defined $pin_build && defined $floor_mk
      && version->parse($pin_build) >= version->parse($floor_mk),
    'B2: the Jenkins-node Strawberry pin is not below the product floor' );
ok( defined $pin_build && defined $pin_msi && index( $pin_msi, $pin_build ) >= 0,
    'B3 control: the pinned MSI name is the pinned build\'s own' );

# ------------------------------------------------------------------
# Parts C and D - doctor and the openssl binary (seats 2 and 5)
# ------------------------------------------------------------------
sub _command_available {
    my ($name) = @_;
    for my $directory ( File::Spec->path ) {
        my $candidate = File::Spec->catfile( $directory, $name );
        return 1 if -f $candidate && -x $candidate;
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
