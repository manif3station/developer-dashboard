use strict;
use warnings;
use utf8;

# Issue 871 pins - Menu shipping defects (the 588 group 11 ticket),
# seated Nora (tester) / Marco (developer), workflow entry
# Create Tests. The master mapping behind the seating stands in
# ~/workspace/d2/nora/records/i871-investigation.md, verified at
# master c337db07c873: all six named defects still reproduce.
#
# The six defects and the subtest that pins each:
#   1. The Windows system-menu helper ships unsupported.
#   2. The Linux system-menu helper ships and builds unsupported.
#   3. No installer manifest names the GTK 3 / Ayatana development
#      packages the Linux helper's build requires.
#   4. On macOS with no menu helper standing, a macmenu collector
#      that is not user-stopped is invisible on the prompt and the
#      page top bar alike, and nothing says why.
#   5. Collector clicks set no click_stay, so a plain click runs
#      the collector and the menu closes behind it.
#   6. A timer-paused collector counts as not_started in the menu
#      summary counts.
#
# Designed reds on master c337db07: the defect assertions in the
# subtests for defects 1, 2 (ship and build), 3, 4, 5 and 6 fail;
# every premise and guard assertion passes. A premise is asserted
# in-cell wherever a defect judgement depends on one, so no defect
# cell can pass vacuously on an unstaged fixture or empty output.
#
# Platform honesty: the distribution and manifest judgements run
# on any leg. The Linux build judgement runs the real Makefile.PL
# configure in a scratch fixture on a Linux leg and is a named
# skip on any other leg (a skip is never a pass); the Windows
# build judgement is source-level on Makefile.PL's helper-source
# selection, because an MSWin32 configure cannot run on this leg,
# and the shipped-artefact judgement for the Windows helper runs
# on every leg. The macOS surfaces in defects 4 and 5 are the
# product's own platform-parameterised Perl projections, exercised
# with platform 'macos' exactly as t/1093 and t/1104 exercise them;
# no native helper is started anywhere in this file.

use Test::More;
use Capture::Tiny qw(capture);
use Config ();
use Cwd ();
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use JSON::XS ();

use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Local::WebSocketProbe;

my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );

plan tests => 10;

sub _slurp {
    my ($path) = @_;
    open my $fh, '<', $path or return '';
    local $/;
    my $text = <$fh>;
    close $fh;
    return defined $text ? $text : '';
}

sub _repo_path { File::Spec->catfile( $REPO, @_ ) }

# ----------------------------------------------------------------
# The shipped-set judgement for defects 1 and 2. A file ships when
# it stands in the tree and neither of the two distribution gates
# the project maintains in-tree excludes it: the Dist::Zilla
# GatherDir exclusions in dist.ini and MANIFEST.SKIP. Dist::Zilla
# itself is not run; the judgement reads the gates themselves.
# The shipped-set judgement is a disjunction over the gates, so
# the two helper subtests below also assert the MANIFEST.SKIP gate
# independently for each helper: a MakeMaker distribution is
# governed by MANIFEST.SKIP alone, and a hole in that one gate
# must red even where dist.ini still excludes the source.
# ----------------------------------------------------------------

my $dist_ini = _slurp( _repo_path('dist.ini') );
my @exclude_filename =
  $dist_ini =~ /^exclude_filename\s*=\s*(\S+)\s*$/mg;
my @exclude_match =
  map { qr/$_/ } $dist_ini =~ /^exclude_match\s*=\s*(.+?)\s*$/mg;
my @manifest_skip =
  map { qr/$_/ }
  grep { $_ ne '' && $_ !~ /^#/ }
  map { my $line = $_; $line =~ s/^\s+//; $line =~ s/\s+$//; $line }
  split /\n/, _slurp( _repo_path('MANIFEST.SKIP') );

sub _ships {
    my ($path) = @_;
    return 0 if !-e _repo_path( split m{/}, $path );
    return 0 if grep { $_ eq $path } @exclude_filename;
    return 0 if grep { $path =~ $_ } @exclude_match;
    return 0 if grep { $path =~ $_ } @manifest_skip;
    return 1;
}

sub _manifest_skip_excludes {
    my ($path) = @_;
    return ( grep { $path =~ $_ } @manifest_skip ) ? 1 : 0;
}

subtest 'premise: the distribution gate files parse, and the shipped-set controls judge' => sub {
    plan tests => 4;
    ok( scalar(@exclude_filename) + scalar(@exclude_match) >= 20,
        'premise: dist.ini exclusions parsed ('
          . ( scalar(@exclude_filename) + scalar(@exclude_match) )
          . ' exclusion lines)' );
    ok( scalar(@manifest_skip) >= 20,
        'premise: MANIFEST.SKIP patterns parsed ('
          . scalar(@manifest_skip) . ' patterns)' );
    ok( _ships('native/system_menu_helper_mac.m'),
        'positive control: the supported macOS helper ships by the same judgement' );
    ok( !_ships('t/1059-websocket-js-bridge-behaviour.t'),
        'negative control: a file both gates exclude does not ship by the same judgement' );
};

subtest 'defect 1: the Windows helper does not ship unsupported' => sub {
    plan tests => 2;
    ok( !_ships('native/system_menu_helper_win.c'),
        'defect 1: native/system_menu_helper_win.c is not in the shipped distribution' );
    ok( _manifest_skip_excludes('native/system_menu_helper_win.c'),
        'defect 1: MANIFEST.SKIP independently excludes the Windows helper, so a MakeMaker distribution does not ship it either' );
};

subtest 'defect 2: the Linux helper does not ship unsupported' => sub {
    plan tests => 2;
    ok( !_ships('native/system_menu_helper_linux.c'),
        'defect 2: native/system_menu_helper_linux.c is not in the shipped distribution' );
    ok( _manifest_skip_excludes('native/system_menu_helper_linux.c'),
        'defect 2: MANIFEST.SKIP independently excludes the Linux helper, so a MakeMaker distribution does not ship it either' );
};

# ----------------------------------------------------------------
# Defect 2, the build half. The fixture is t/15's: the minimal
# source set Makefile.PL configures from, copied to a scratch
# directory, with a stub pkg-config on PATH whose answers the
# test controls and whose invocations are logged, so the premise
# "the GTK/Ayatana modules were reported present when the build
# decision was taken" is asserted from the log, never assumed.
# ----------------------------------------------------------------

subtest 'defect 2: the Linux helper is not built by the distribution configure' => sub {
    plan tests => 7;
  SKIP: {
        skip 'the Linux configure judgement runs on a Linux leg only', 7
          if $^O ne 'linux';

        my $fixture = tempdir( CLEANUP => 1 );
        make_path( File::Spec->catdir( $fixture, 'lib', 'Developer', 'Dashboard' ) );
        copy( _repo_path('Makefile.PL'), File::Spec->catfile( $fixture, 'Makefile.PL' ) )
          or die "copy Makefile.PL: $!";
        copy( _repo_path( 'lib', 'Developer', 'Dashboard.pm' ),
            File::Spec->catfile( $fixture, 'lib', 'Developer', 'Dashboard.pm' ) )
          or die "copy Dashboard.pm: $!";
        copy( _repo_path( 'lib', 'Developer', 'Dashboard', 'Version.pm' ),
            File::Spec->catfile( $fixture, 'lib', 'Developer', 'Dashboard', 'Version.pm' ) )
          or die "copy Version.pm: $!";
        make_path( File::Spec->catdir( $fixture, 'xlib' ) );
        copy( _repo_path( 'xlib', 'HtmlEscape.xs' ),
            File::Spec->catfile( $fixture, 'xlib', 'HtmlEscape.xs' ) )
          or die "copy HtmlEscape.xs: $!";
        make_path( File::Spec->catdir( $fixture, 'share' ) );

        my $fake_bin = File::Spec->catdir( $fixture, 'fake-bin' );
        make_path($fake_bin);
        my $pkg_log = File::Spec->catfile( $fixture, 'pkg-config.log' );
        my $fake_pkg_config = File::Spec->catfile( $fake_bin, 'pkg-config' );
        open my $pfh, '>', $fake_pkg_config or die "write stub pkg-config: $!";
        print {$pfh} <<'STUB';
#!/usr/bin/env perl
use strict;
use warnings;
if ( my $log = $ENV{DD_TEST_PKG_CONFIG_LOG} ) {
    if ( open my $lh, '>>', $log ) {
        print {$lh} join( ' ', @ARGV ), "\n";
        close $lh;
    }
}
exit( ( ( $ENV{DD_TEST_PKG_CONFIG_STATUS} // 1 ) == 0 ) ? 0 : 1 );
STUB
        close $pfh or die "close stub pkg-config: $!";
        chmod 0755, $fake_pkg_config or die "chmod stub pkg-config: $!";

        my $run_configure = sub {
            my (%env) = @_;
            my ( $stdout, $stderr, $exit ) = capture {
                my $original = Cwd::cwd();
                chdir $fixture or die "chdir fixture: $!";
                local $ENV{HOME} = $fixture;
                local $ENV{PATH} =
                  join $Config::Config{path_sep}, $fake_bin, ( $ENV{PATH} // '' );
                local $ENV{DD_TEST_PKG_CONFIG_LOG}    = $pkg_log;
                local $ENV{DD_TEST_PKG_CONFIG_STATUS} = $env{status};
                local $ENV{DD_REQUIRE_SYSTEM_MENU_HELPER} = $env{require};
                my $rc = system( $^X, 'Makefile.PL' );
                my $code = $rc == -1 ? -1 : $rc >> 8;
                chdir $original or die "chdir back: $!";
                $code;
            };
            return ( $stdout, $stderr, $exit );
        };

        my ( undef, undef, $exit1 ) = $run_configure->( status => 0, require => 0 );
        is( $exit1, 0, 'premise: configure with the GTK/Ayatana modules present succeeds' );
        my $makefile1 = _slurp( File::Spec->catfile( $fixture, 'Makefile' ) );
        ok( length $makefile1, 'premise: configure generated a Makefile' );
        my $log1 = _slurp($pkg_log);
        ok( $log1 =~ /ayatana-appindicator3-0\.1/ && $log1 =~ /gtk\+-3\.0/,
            'premise: the configure probed pkg-config for ayatana-appindicator3-0.1 and gtk+-3.0, so the build decision was taken with the modules reported present' );
        unlike( $makefile1, qr/system_menu_helper_linux\.c/,
            'defect 2: the generated Makefile never compiles the unsupported Linux helper' );
        unlike( $makefile1, qr/^build-system-menu-helper:/m,
            'defect 2: the generated Makefile carries no system-menu helper build target on Linux' );

        my ( undef, undef, $exit2 ) = $run_configure->( status => 0, require => 1 );
        my $log2 = _slurp($pkg_log);
        ok( length($log2) > length($log1),
            'premise: the required-helper configure probed pkg-config again' );
        my $makefile2 = _slurp( File::Spec->catfile( $fixture, 'Makefile' ) );
        ok( !( $exit2 == 0 && $makefile2 =~ /system_menu_helper_linux\.c/ ),
            'defect 2: even with the helper required by the environment, configure does not produce a build of the unsupported Linux helper' );
    }
};

# ----------------------------------------------------------------
# Defect 1, the build half. An MSWin32 configure cannot run on
# this leg, so the pin judges the selection point itself:
# Makefile.PL must not select the Windows helper source for a
# build. The shipped-artefact judgement for the same helper, in
# the defect 1 subtest above, runs on every leg. The selection is
# judged in every quote spelling ('...', "..." and q{...}): the
# hostile read of the fix found a q{}-spelled splice of the
# MSWin32 branch reddened nothing under single-quote-only
# patterns (Nora's hostile read, issue 871).
# ----------------------------------------------------------------

my $makefile_pl = _slurp( _repo_path('Makefile.PL') );

subtest 'defect 1: Makefile.PL does not select the Windows helper for a build' => sub {
    plan tests => 2;
    like( $makefile_pl, qr/\$helper_source\s*=\s*(?:'native\/system_menu_helper_mac\.m'|"native\/system_menu_helper_mac\.m"|q\{native\/system_menu_helper_mac\.m\})/,
        'positive control: Makefile.PL still selects the supported macOS helper source, in any quote spelling' );
    unlike( $makefile_pl, qr/\$helper_source\s*=\s*(?:'native\/system_menu_helper_win\.c'|"native\/system_menu_helper_win\.c"|q\{native\/system_menu_helper_win\.c\})/,
        'defect 1: Makefile.PL does not select native/system_menu_helper_win.c as a helper source, in any quote spelling' );
};

# ----------------------------------------------------------------
# The manifest judgement for defect 3. A manifest installs a
# package only when the package stands as an entry in the
# manifest's own format: these four files are package lists, one
# bare package name per line, with # lines as comments. A mention
# anywhere else in the file - a comment, a note, prose - installs
# nothing and must not judge as an installation, so the judgement
# reads entry lines only: non-blank, non-comment, a single token.
# (June's 871 pin attack, FAULT 1: the whole-text family matches
# this subtest used before greened on comment-only lines in
# apkfile, dnfile and brewfile that installed nothing. Her delta
# re-attack then showed the brew cells still took a punctuated
# mention token - "gtk+3:" or "[ayatana-appindicator]" standing
# alone - for an installation, so the brew patterns below are
# anchored to the shape of a brew formula name itself: lowercase
# alphanumeric runs joined by single name separators (+ . _ @ -),
# beginning and ending on a name character. A token carrying any
# other punctuation is a mention, not an entry.)
# ----------------------------------------------------------------

sub _manifest_entries {
    my ($text) = @_;
    return grep { $_ ne '' && $_ !~ /^#/ && $_ =~ /^\S+$/ }
      map { my $line = $_; $line =~ s/^\s+//; $line =~ s/\s+$//; $line }
      split /\n/, $text;
}

sub _manifest_installs {
    my ( $text, $entry_qr ) = @_;
    my @hits = grep { $_ =~ $entry_qr } _manifest_entries($text);
    return @hits ? 1 : 0;
}

# ----------------------------------------------------------------
# Defect 3. The defect is an inconsistency: a Linux helper whose
# build needs the GTK 3 / Ayatana development packages, while no
# installer manifest provides them. Either disposition closes
# it - the helper stops shipping and being selected for a build,
# or every manifest names the packages - so the pin judges the
# manifests exactly when the helper still lives, and otherwise
# judges that Makefile.PL no longer names the packages as an
# install requirement. The manifest cells judge package entries
# in each file's own format, per the _manifest_installs judgement
# above: the Debian names exactly, the Alpine -dev and Fedora
# -devel forms, and a brew formula name naming the family. The count
# differs by disposition, so this
# one subtest closes with done_testing; both branches and their
# counts are enumerated in the pin record.
# ----------------------------------------------------------------

subtest 'defect 3: the GTK/Ayatana packages the Linux build needs are in the installer manifests' => sub {
    my %manifest = map { $_ => _slurp( _repo_path($_) ) }
      qw(aptfile apkfile dnfile brewfile);
    for my $name (qw(aptfile apkfile dnfile brewfile)) {
        ok( length $manifest{$name}, "premise: $name read from the tree" );
    }
    my $helper_live = _ships('native/system_menu_helper_linux.c')
      || $makefile_pl =~ /\$helper_source\s*=\s*'native\/system_menu_helper_linux\.c'/;
    if ($helper_live) {
        ok( _manifest_installs( $manifest{aptfile}, qr/^libgtk-3-dev$/ ),
            'defect 3: aptfile installs libgtk-3-dev, which the Linux helper build requires' );
        ok( _manifest_installs( $manifest{aptfile}, qr/^libayatana-appindicator3-dev$/ ),
            'defect 3: aptfile installs libayatana-appindicator3-dev, which the Linux helper build requires' );
        my %entry_for = (
            apkfile  => [ qr/^gtk\S*-dev$/, qr/^(?=\S*(?:ayatana|appindicator))\S*-dev$/ ],
            dnfile   => [ qr/^gtk\S*-devel$/, qr/^(?=\S*(?:ayatana|appindicator))\S*-devel$/ ],
            brewfile => [ qr/^(?=[a-z0-9]+(?:[+._@-][a-z0-9]+)*$)gtk\S*$/,
                qr/^(?=[a-z0-9]+(?:[+._@-][a-z0-9]+)*$)\S*(?:ayatana|appindicator)\S*$/ ],
        );
        for my $name (qw(apkfile dnfile brewfile)) {
            ok( _manifest_installs( $manifest{$name}, $entry_for{$name}[0] ),
                "defect 3: $name installs a GTK development package for the Linux helper build" );
            ok( _manifest_installs( $manifest{$name}, $entry_for{$name}[1] ),
                "defect 3: $name installs an Ayatana/AppIndicator development package for the Linux helper build" );
        }
    }
    else {
        unlike( $makefile_pl, qr/libgtk-3-dev/,
            'defect 3: the Linux helper no longer lives, and Makefile.PL no longer names libgtk-3-dev as an install requirement' );
        unlike( $makefile_pl, qr/libayatana-appindicator3-dev/,
            'defect 3: the Linux helper no longer lives, and Makefile.PL no longer names libayatana-appindicator3-dev as an install requirement' );
    }
    done_testing();
};

# ----------------------------------------------------------------
# Defect 4 fixture (the t/1104 pattern): a fresh home in which no
# runner and no menu helper has ever been started - the no-helper
# state is staged by construction - holding a macmenu collector
# that is not user-stopped, a plain collector, and a macmenu
# collector the user has stopped.
# ----------------------------------------------------------------

sub _fixture_home {
    my (@jobs) = @_;
    my $home = Local::WebSocketProbe::make_home();
    make_path( File::Spec->catdir( $home, 'work' ) );
    my @roots = grep { -d } map { "$home/$_" } qw(projects src work);
    require Developer::Dashboard::PathRegistry;
    require Developer::Dashboard::Config;
    my $paths = Developer::Dashboard::PathRegistry->new(
        home            => $home,
        cwd             => File::Spec->catdir( $home, 'work' ),
        workspace_roots => \@roots,
        project_roots   => \@roots,
    );
    my $config = Developer::Dashboard::Config->for_path_config($paths);
    my $global = $config->load_global;
    $global->{collectors} = [@jobs];
    $config->save_global($global);
    return ( $home, $paths, $config );
}

subtest 'defect 4: with no helper standing, the macmenu collector is not silently invisible' => sub {
    plan tests => 15;
    my @jobs = (
        { name => 'nohelp', command => 'true', cwd => 'home', interval => 60,
          indicator => { name => 'nohelp', icon => 'H', label => 'NoHelp', macmenu => 1 } },
        { name => 'plain', command => 'true', cwd => 'home', interval => 60,
          indicator => { name => 'plain', icon => 'N', label => 'Plain' } },
        { name => 'stopped', command => 'true', cwd => 'home', interval => 60,
          indicator => { name => 'stopped', icon => 'S', label => 'Stopped', macmenu => 1 } },
    );
    my ( $home, $paths, $config ) = _fixture_home(@jobs);

    # The lock seam is set to this fixture's lock path before the
    # first render, and the same path serves the live-record and
    # zero-boundary cases below: every standing judgement in this
    # subtest reads the fixture's record state, never the record
    # of the account running the suite (issue 871).
    my $lock_file = File::Spec->catfile( $home, 'system-menu.lock' );
    my $write_lock = sub {
        my ($record) = @_;
        open my $lfh, '>', $lock_file or die "write lock record: $!";
        print {$lfh} $record;
        close $lfh;
    };
    local $ENV{DEVELOPER_DASHBOARD_SYSTEM_MENU_LOCK} = $lock_file;

    require Developer::Dashboard::Collector;
    my $collector = Developer::Dashboard::Collector->new( paths => $paths );
    for my $name (qw(nohelp plain stopped)) {
        $collector->mark_run_started( $name, { last_started_at => '2026-01-01T00:00:00' } );
        $collector->mark_run_finished( $name, exit_code => 0 );
    }
    $collector->record_stopped('stopped');
    require Developer::Dashboard::JSON;
    my $stop_file = File::Spec->catfile( $paths->collector_dir('stopped'), 'status.json' );
    my $srec = Developer::Dashboard::JSON::json_decode( _slurp($stop_file) );
    $srec->{last_completed_at} = '2026-01-01T00:00:01';
    $srec->{last_run}          = '2026-01-01T00:00:01';
    open my $sofh, '>', $stop_file or die "rewrite stop record: $!";
    print {$sofh} Developer::Dashboard::JSON::json_encode($srec);
    close $sofh;

    require Developer::Dashboard::IndicatorStore;
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->sync_collectors( $config->collectors );
    for my $name (qw(nohelp plain stopped)) {
        my $rec = $store->get_indicator($name);
        $store->set_indicator( $name, %{ $rec || {} }, status => 'ok' );
    }
    my @records = $store->list_indicators;
    my ($nohelp_rec) = grep { $_->{name} eq 'nohelp' } @records;
    ok( $nohelp_rec && $nohelp_rec->{macmenu},
        'premise: the synced record for the macmenu collector carries macmenu true, and no helper stands in this fixture' );

    require Developer::Dashboard::Prompt;
    my $prompt = Developer::Dashboard::Prompt->new(
        paths      => $paths,
        indicators => $store,
    );
    my $cwd = File::Spec->catdir( $home, 'work' );
    my $rendered = do {
        local $ENV{HOME} = $home;
        $prompt->render( cwd => $cwd, platform => 'macos' );
    };
    like( $rendered, qr/\x{2705}N/,
        'premise: the plain collector renders on the macOS prompt line' );
    unlike( $rendered, qr/\x{2705}S/,
        'guard: the user-stopped collector stays off the macOS prompt line' );
    ok( $rendered =~ /\x{2705}H/ || $rendered =~ /helper/i,
        'defect 4: on the prompt, the unstopped macmenu collector still shows, or the missing helper is named - it does not silently vanish' );

    my @items = $store->page_header_items(
        indicators => \@records,
        platform   => 'macos',
    );
    my %prog = map { $_->{prog} => $_ } @items;
    ok( $prog{plain}, 'premise: the plain collector stands in the macOS top bar' );
    ok( $prog{stopped},
        'guard: the user-stopped collector still stands in the macOS top bar, as issue 294 settled - the macmenu move never takes a stopped collector' );
    my $bar_names_helper = grep {
        ( $_->{alias} // '' ) =~ /helper/i
          || ( $_->{status} // '' ) =~ /helper/i
          || ( $_->{state} // '' ) =~ /helper/i
    } @items;
    ok( $prog{nohelp} || $bar_names_helper,
        'defect 4: in the top bar, the unstopped macmenu collector still shows, or the missing helper is named - it does not silently vanish' );

    # The zero boundary of the same judgement (Gitar's point on
    # PR 907, ruled inside defect 4): a lock record naming pid 0
    # must not read as a standing helper. kill with pid 0 probes
    # the caller's own process group and always succeeds, so a
    # zero record would hide the collector on both surfaces
    # while no helper stands. The records are staged through the
    # lock-path seam into this fixture; the live-record premises
    # first prove the staged record governs the judgement on both
    # surfaces, so the zero cells cannot pass vacuously on an
    # unread seam. The seam and the record writer stand from
    # before the first render above; the same fixture path serves
    # here.

    $write_lock->("spawning $$\n");
    my $live_rendered = do {
        local $ENV{HOME} = $home;
        $prompt->render( cwd => $cwd, platform => 'macos' );
    };
    unlike( $live_rendered, qr/\x{2705}H/,
        'premise: a staged record naming a live pid reads as a standing helper, and the macmenu collector leaves the prompt' );
    my @live_items = $store->page_header_items(
        indicators => \@records,
        platform   => 'macos',
    );
    my %live_prog = map { $_->{prog} => $_ } @live_items;
    ok( !$live_prog{nohelp},
        'premise: a staged record naming a live pid reads as a standing helper, and the macmenu collector leaves the top bar' );

    for my $spelling ( '0', 'spawning 0', '000' ) {
        $write_lock->("$spelling\n");
        my $zero_rendered = do {
            local $ENV{HOME} = $home;
            $prompt->render( cwd => $cwd, platform => 'macos' );
        };
        ok( $zero_rendered =~ /\x{2705}H/ || $zero_rendered =~ /helper/i,
            "defect 4: a lock record naming pid 0 ('$spelling') does not read as a standing helper - on the prompt, the unstopped macmenu collector still shows, or the missing helper is named" );
        my @zero_items = $store->page_header_items(
            indicators => \@records,
            platform   => 'macos',
        );
        my %zero_prog = map { $_->{prog} => $_ } @zero_items;
        my $zero_bar_names_helper = grep {
            ( $_->{alias} // '' ) =~ /helper/i
              || ( $_->{status} // '' ) =~ /helper/i
              || ( $_->{state} // '' ) =~ /helper/i
        } @zero_items;
        ok( $zero_prog{nohelp} || $zero_bar_names_helper,
            "defect 4: a lock record naming pid 0 ('$spelling') does not read as a standing helper - in the top bar, the unstopped macmenu collector still shows, or the missing helper is named" );
    }
};

# ----------------------------------------------------------------
# Defect 5. The wire build is fed through System::Menu's own
# build, with the native seam stubbed exactly as t/1146 stubs it,
# and the judgement reads the native item payload of the run
# command the menu hands the helper: the same payload the helper
# builds its menu from.
# ----------------------------------------------------------------

subtest 'defect 5: collector entries reach the helper with click_stay set' => sub {
    plan tests => 9;
    my @jobs = (
        { name => 'stayone', command => 'true', cwd => 'home', interval => 60,
          indicator => { name => 'stayone', icon => 'A', label => 'StayOne', macmenu => 1 } },
        { name => 'staytwo', command => 'true', cwd => 'home', interval => 60,
          indicator => { name => 'staytwo', icon => 'B', label => 'StayTwo', macmenu => 1 } },
    );
    my ( $home, $paths, $config ) = _fixture_home(@jobs);

    require Developer::Dashboard::IndicatorStore;
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->sync_collectors( $config->collectors );
    for my $name (qw(stayone staytwo)) {
        my $rec = $store->get_indicator($name);
        $store->set_indicator( $name, %{ $rec || {} }, status => 'ok' );
    }
    my @records = $store->list_indicators;

    require Developer::Dashboard::SystemMenu;
    my $items = do {
        local $ENV{HOME} = $home;
        Developer::Dashboard::SystemMenu->items_for_platform(
            config     => $config->merged,
            indicators => \@records,
            platform   => 'macos',
        );
    };
    is( scalar @{$items}, 1, 'premise: the macOS projection is exactly one summary item' );
    is( scalar @{ $items->[0]{menu} }, 2,
        'premise: the summary item lists both opted-in collectors' );
    my $wire = do {
        local $ENV{HOME} = $home;
        Developer::Dashboard::SystemMenu->wire_items($items);
    };
    ok( ( grep { ref( $_->{click} ) eq 'CODE' } @{ $wire->[0]{menu} } ) == 2,
        'premise: every wire entry carries a live click, so the entries are click entries, not greyed text' );

    require Developer::Dashboard::System::Menu;
    my @ops;
    my $menu = Developer::Dashboard::System::Menu->menu();
    {
        no warnings 'redefine';
        local *Developer::Dashboard::System::Menu::_start = sub { 1 };
        local *Developer::Dashboard::System::Menu::_command_json = sub {
            push @ops, JSON::XS->new->utf8->decode( $_[0] );
            return 1;
        };
        local *Developer::Dashboard::System::Menu::_read_events = sub { q{} };
        my $checks = 0;
        local *Developer::Dashboard::System::Menu::_running = sub {
            return ++$checks <= 1 ? 1 : 0;
        };
        $menu->run($wire);
    }
    my ($run_op) = grep { ( $_->{op} // '' ) eq 'run' } @ops;
    ok( $run_op, 'premise: the menu run command reached the helper seam' );
    my @children = @{ $run_op->{items}[0]{menu} // [] };
    is( scalar @children, 2, 'premise: the helper payload carries both collector entries' );
    is_deeply( [ map { $_->{name} } @children ], [qw(stayone staytwo)],
        'guard: the helper payload entries are the two collectors, in configuration order' );
    ok( ( grep { ( $_->{click} // '' ) eq 'callback' } @children ) == 2,
        'guard: every entry reaches the helper with its click as a callback' );
    ok( $children[0]{click_stay},
        'defect 5: the first collector entry reaches the helper with click_stay true, so its click does not close the menu' );
    ok( $children[1]{click_stay},
        'defect 5: the second collector entry reaches the helper with click_stay true, so its click does not close the menu' );
};

# ----------------------------------------------------------------
# Defect 6, the counting layer itself. _bucket_counts and
# _summary_title are judged directly, as t/250 judges
# System::Menu's private helpers.
# ----------------------------------------------------------------

subtest 'defect 6: a paused status counts as paused, not as not_started' => sub {
    plan tests => 8;
    require Developer::Dashboard::SystemMenu;
    is( Developer::Dashboard::SystemMenu::_bucket_counts( { status => 'ok' } )->{good},
        1, 'guard: an ok entry still counts as good' );
    is( Developer::Dashboard::SystemMenu::_bucket_counts( { status => 'error' } )->{done},
        1, 'guard: an error entry still counts as done' );
    is( Developer::Dashboard::SystemMenu::_bucket_counts( { status => 'running' } )->{collecting},
        1, 'guard: a running entry still counts as collecting' );
    is( Developer::Dashboard::SystemMenu::_bucket_counts( {} )->{not_started},
        1, 'guard: an entry with no status - never run - still counts as not_started' );
    my $paused = Developer::Dashboard::SystemMenu::_bucket_counts( { status => 'paused' } );
    is( $paused->{not_started}, 0,
        'defect 6: a paused entry does not count as not_started' );
    is( $paused->{paused} // 'none', 1,
        'defect 6: a paused entry counts in a paused bucket of its own' );
    my $mixed = Developer::Dashboard::SystemMenu::_bucket_counts(
        { status => 'ok' }, { status => 'error' }, { status => 'running' },
        { status => 'paused' }, {},
    );
    my $total = 0;
    $total += $_ for values %{$mixed};
    is( $total, 5, 'guard: the buckets still partition the entries - the counts sum to the entry count' );
    # The title judgement is staged so the paused count and the
    # not_started count differ - one paused entry against two
    # never-run entries. A title that reads the not_started count
    # beside the pause glyph shows 3 here on master and 2 under a
    # counting-only fix; only a title that reads the paused count
    # beside the glyph shows 1. (June's 871 pin attack, FAULT 2:
    # with a lone paused entry the two counts coincide at 1, and
    # the assertion passed on master by reading the defect's own
    # output, so it could not guard anything.)
    my $title_counts = Developer::Dashboard::SystemMenu::_bucket_counts(
        { status => 'paused' }, {}, {},
    );
    like( Developer::Dashboard::SystemMenu::_summary_title($title_counts),
        qr/\x{23F8}\x{FE0F}1/,
        'defect 6: the summary title shows the paused count beside the pause glyph, not the not_started count' );
};

# ----------------------------------------------------------------
# Defect 6, the live path: a cron collector outside its window is
# settled to the paused status by refresh_summary itself (the
# t/1157 staging), and the counts the refresh returns must file
# that entry as paused. The expression is built relative to the
# run moment - a weekday two days on, so no clock boundary a
# seconds-long run can cross moves it inside its window - and
# the window judgement itself is asserted as a premise. Two
# never-run collectors stand in the same configuration, so the
# refreshed summary's paused count (1) and not_started count (2)
# differ and the title judgement below can tell them apart.
# ----------------------------------------------------------------

subtest 'defect 6: refresh_summary files a timer-paused entry as paused' => sub {
    plan tests => 6;
    require Developer::Dashboard::SystemMenu;
    require Developer::Dashboard::CronSchedule;
    my @now = localtime();
    my ( $m1, $m2 );
    for my $pair ( [ 0, 30 ], [ 15, 45 ], [ 5, 35 ], [ 20, 50 ], [ 10, 40 ] ) {
        next if $now[1] == $pair->[0] || $now[1] == $pair->[1];
        ( $m1, $m2 ) = @{$pair};
        last;
    }
    my $other_wday = ( $now[6] + 2 ) % 7;
    my $expr = "$m1,$m2 $now[2] * * $other_wday";
    ok( !Developer::Dashboard::CronSchedule::cron_expression_within_window_now($expr),
        "premise: the staged cron expression ($expr) is outside its window now" );
    my $collector = {
        name      => 'paused.stat',
        cron      => $expr,
        indicator => { macmenu => JSON::XS::true, icon => 'W' },
    };
    # Two never-run collectors stand beside the paused one, so the
    # refreshed counts hold a not_started count of 2 against a
    # paused count of 1: the title judgement below can then tell a
    # title that reads the paused count beside the pause glyph
    # from one that reads the not_started count there (3 on
    # master, 2 under a counting-only fix). June's 871 pin attack,
    # FAULT 2, is the reason this staging is not a lone entry.
    my @never_run = map {
        +{  name      => "never-run-$_.stat",
            indicator => { macmenu => JSON::XS::true, icon => 'N' },
          }
    } ( 1, 2 );
    my $config = { collectors => [ $collector, @never_run ] };
    my $base   = Developer::Dashboard::SystemMenu->items_for_platform(
        config     => $config,
        indicators => [],
        platform   => 'macos',
    )->[0];
    my $refreshed = Developer::Dashboard::SystemMenu->refresh_summary(
        $base, [ { name => 'paused.stat' } ], [], $config );
    my ($entry) = grep { $_->{name} eq 'paused.stat' } @{ $refreshed->{menu} || [] };
    is( $entry && $entry->{status}, 'paused',
        'premise: the refresh settles the out-of-window entry to the paused status' );
    is( scalar( grep { $_->{name} =~ /^never-run-/ } @{ $refreshed->{menu} || [] } ),
        2, 'premise: both never-run collectors stand in the refreshed menu' );
    is( $refreshed->{counts}{paused} // 'none', 1,
        'defect 6: the refreshed summary counts the paused entry as paused' );
    is( $refreshed->{counts}{not_started}, 2,
        'defect 6: the refreshed summary counts only the two never-run entries as not_started - the paused entry is not filed there' );
    like( $refreshed->{title}, qr/\x{23F8}\x{FE0F}1/,
        'defect 6: the refreshed title shows the paused count beside the pause glyph, not the not_started count' );
};

__END__

=head1 NAME

t/1293-issue871-menu-shipping.t - issue 871 pins for the menu shipping defects

=head1 PURPOSE

Pins the six menu shipping defects of issue 871 (the 588 group 11
ticket) at master: the Windows and Linux system-menu helpers ship
and build unsupported, no installer manifest names the GTK 3 /
Ayatana development packages, a macmenu collector is silently
invisible on macOS when no menu helper stands, collector clicks
set no click_stay, and a timer-paused collector counts as
not_started. Each defect carries designed-red assertions on the
master the ticket was mapped against; premises are asserted
in-cell so no defect cell can pass vacuously.

=head1 WHY IT EXISTS

Tim's issue 588 hostile-read sweep found the group in the shipped
product, and Nora's master mapping (i871-investigation.md) verified
all six still reproduce at c337db07c873 after the revolution
merge. The ticket requires the defects fixed at full strength
through the workflow, pins first; this file is the Create Tests
stage for the Nora/Marco pair.

=head1 WHEN TO USE

Run when the native helper shipping or build disposition, the
installer manifests, the macOS menu move filters, the wire build,
or the summary bucket counting changes.

=head1 HOW TO USE

Run with prove in the usual way. The file stages its own fixture
homes and a scratch Makefile.PL configure; it starts no helper,
no runner and no server.

=head1 WHAT USES IT

Nothing in the product uses this file; it is a test.

=head1 EXAMPLES

    prove -Ilib -Iblib/lib -Iblib/arch t/1293-issue871-menu-shipping.t

=cut
