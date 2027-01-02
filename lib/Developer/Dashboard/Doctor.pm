package Developer::Dashboard::Doctor;

use strict;
use warnings;

our $VERSION = '6.59';

use File::Find ();
use File::Spec;
use Time::Local qw(timegm);
use Capture::Tiny qw(capture);
use Encode qw(decode encode FB_CROAK LEAVE_SRC);
use Unicode::Normalize qw(NFC);

use Developer::Dashboard::Config ();
use Developer::Dashboard::InternalCLI ();
use Developer::Dashboard::JSON qw(json_decode);
use Developer::Dashboard::PathsRegistryArg qw(require_paths_arg);
use Developer::Dashboard::Platform qw(effective_mode_octal);

# new(%args)
# Constructs the d2 doctor runtime service.
# Input: paths object.
# Output: Developer::Dashboard::Doctor object.
sub new {
    my ( $class, %args ) = @_;
    my $paths = require_paths_arg(%args);
    return bless { paths => $paths }, $class;
}

# run(%args)
# Audits dashboard runtime trees for owner-only file-system permissions,
# checks staged helper drift, and merges any pre-run doctor hook results
# exported through RESULT.
# Input: optional fix boolean.
# Output: hash reference with ok flag, root reports, issues, and hook results.
sub run {
    my ( $self, %args ) = @_;
    my $fix = $args{fix} ? 1 : 0;
    my @roots = $self->_audit_roots( fix => $fix );
    my @helper_issues = $self->_helper_issues( fix => $fix );
    my @shell_issues = $self->_shell_bootstrap_issues( fix => $fix );
    my @ssl_issues = $self->_ssl_certificate_issues( now => $args{now} );
    my @issues = map { @{ $_->{issues} || [] } } @roots;
    push @issues, @helper_issues;
    push @issues, @shell_issues;
    push @issues, @ssl_issues;
    push @issues, $self->_legacy_page_name_issues( fix => $fix );
    my $hooks = $self->_doctor_hook_results;
    my @hook_failures = grep { ( $_->{exit_code} || 0 ) != 0 } values %{$hooks};

    return {
        ok            => @issues || @hook_failures ? 0 : 1,
        fix_applied   => $fix,
        roots         => \@roots,
        issues        => \@issues,
        issue_count   => scalar @issues,
        helper_issues => \@helper_issues,
        shell_issues  => \@shell_issues,
        hooks         => $hooks,
        hook_failures => scalar @hook_failures,
    };
}

# _audit_roots(%args)
# Audits the known new and older dashboard roots when they exist.
# Input: optional fix boolean.
# Output: list of root audit hash references.
sub _audit_roots {
    my ( $self, %args ) = @_;
    my %seen;
    my @reports;
    for my $root ( $self->_known_roots ) {
        next if !$root->{path} || $seen{ $root->{path} }++;
        push @reports, $self->_audit_root( %{$root}, fix => $args{fix} );
    }
    return @reports;
}

# _known_roots()
# Returns the current and older dashboard roots that should be audited.
# Input: none.
# Output: list of hash references with label and path keys.
sub _known_roots {
    my ($self) = @_;
    return (
        {
            label => 'home_runtime',
            path  => $self->{paths}->home_runtime_path,
        },
        map {
            +{
                label => $_->{label},
                path  => $self->{paths}->home_path( $_->{name} ),
            }
        } (
            { label => 'legacy_bookmarks', name => 'bookmarks' },
            { label => 'legacy_config',    name => 'config' },
            { label => 'legacy_cli',       name => 'cli' },
            { label => 'legacy_checkers',  name => 'checkers' },
        ),
    );
}

# _audit_root(%args)
# Audits one runtime root recursively for owner-only directory and file modes.
# Input: root path, label, and optional fix boolean.
# Output: hash reference with root metadata and any discovered permission issues.
sub _audit_root {
    my ( $self, %args ) = @_;
    my $path = $args{path} || die 'Missing audit root path';
    my $label = $args{label} || die 'Missing audit root label';
    my $fix = $args{fix} ? 1 : 0;

    return {
        label       => $label,
        path        => $path,
        exists      => 0,
        issue_count => 0,
        issues      => [],
    } if !-e $path;

    my @issues;
    File::Find::find(
        {
            no_chdir => 1,
            wanted   => sub {
                # File::Find spells names with forward slashes on Windows
                # even when the starting path uses backslashes, while
                # File::Spec spells the same directory with backslashes, so
                # the raw name never equals a catdir-built path and no
                # consumer could match an issue back to its path. Canonicalise
                # at this boundary (a no-op on Unix) so issue paths, the fix
                # path and the audit all speak one spelling.
                my $entry = File::Spec->canonpath( $File::Find::name );
                my $issue = $self->_permission_issue_for_path($entry);
                return if !$issue;
                if ($fix) {
                    $self->{paths}->secure_path_permissions(
                        $entry,
                        executable => $issue->{expected_mode} eq '0700' ? 1 : 0,
                    );
                    $issue->{fixed} = 1;
                    $issue->{current_mode} = $issue->{expected_mode};
                }
                push @issues, $issue;
            },
        },
        $path,
    );

    return {
        label       => $label,
        path        => $path,
        exists      => 1,
        issue_count => scalar @issues,
        issues      => \@issues,
    };
}

# _permission_issue_for_path($path)
# Checks whether one path deviates from the owner-only runtime policy.
# Input: file or directory path string.
# Output: hash reference describing the mismatch, or undef when compliant.
sub _permission_issue_for_path {
    my ( $self, $path ) = @_;
    return if !defined $path || $path eq '';

    # Windows is no longer exempt from the mode audit: the product sets real
    # owner-only ACLs there now, and _mode_octal reads the DACL back, so a
    # mode mismatch both passes and fails for a real reason and --fix can
    # actually repair it.
    my $mode = _mode_octal($path);
    return if !defined $mode;

    my $expected = -d $path ? '0700' : ( -x $path ? '0700' : '0600' );
    return if $mode eq $expected;

    return {
        path          => _reportable_path($path),
        kind          => -d $path ? 'directory' : 'file',
        current_mode  => $mode,
        expected_mode => $expected,
        fixed         => 0,
    };
}

# _doctor_hook_results()
# Decodes any doctor hook results exported through RESULT.
# Input: none.
# Output: hash reference of hook result hashes.
sub _doctor_hook_results {
    my ($self) = @_;
    return {} if !defined $ENV{RESULT} || $ENV{RESULT} eq '';
    my $results = json_decode( $ENV{RESULT} );
    die 'Doctor hook RESULT must decode to a hash'
      if ref($results) ne 'HASH';
    return $results;
}

# _helper_issues(%args)
# Audits the staged managed helper namespace for missing or stale dashboard
# helper assets and optionally restages them through the managed helper path.
# Input: optional fix boolean.
# Output: list of helper issue hash references.
sub _helper_issues {
    my ( $self, %args ) = @_;
    my $fix = $args{fix} ? 1 : 0;
    my $helper_root = File::Spec->catdir( $self->{paths}->cli_root, 'dd' );
    my @issues;

    for my $name ( '_dashboard-core', Developer::Dashboard::InternalCLI::helper_names() ) {
        my $path = File::Spec->catfile( $helper_root, $name );
        my $issue = $self->_helper_issue_for_path( name => $name, path => $path );
        push @issues, $issue if $issue;
    }

    if ( $fix && @issues ) {
        Developer::Dashboard::InternalCLI::ensure_helpers( paths => $self->{paths} );
        for my $issue (@issues) {
            my $post_issue = $self->_helper_issue_for_path(
                name => $issue->{helper_name},
                path => $issue->{path},
            );
            $issue->{fixed} = $post_issue ? 0 : 1;
        }
    }

    return @issues;
}

# _helper_issue_for_path(%args)
# Compares one staged managed helper file against the currently shipped helper
# body and reports missing or stale content drift.
# Input: helper name plus expected staged path.
# Output: hash reference describing the helper drift, or undef when current.
sub _helper_issue_for_path {
    my ( $self, %args ) = @_;
    my $name = $args{name} || die 'Missing helper audit name';
    my $path = $args{path} || die 'Missing helper audit path';
    my $expected = Developer::Dashboard::InternalCLI::_managed_helper_content($name);

    if ( !-f $path ) {
        return {
            path          => $path,
            kind          => 'helper',
            helper_name   => $name,
            current_mode  => 'missing',
            expected_mode => 'managed-helper-current',
            problem       => 'missing managed helper',
            fixed         => 0,
        };
    }

    open my $fh, '<:raw', $path or die "Unable to read $path: $!";
    local $/;
    my $current = <$fh>;
    close $fh;

    return undef if $current eq $expected;

    return {
        path          => $path,
        kind          => 'helper',
        helper_name   => $name,
        current_mode  => 'stale',
        expected_mode => 'managed-helper-current',
        problem       => 'stale managed helper content',
        fixed         => 0,
    };
}

# _shell_bootstrap_issues(%args)
# Audits shell bootstrap files for dashboard-managed lines that are unreachable
# in non-interactive shells such as tmux status commands on Debian-family bash
# setups, and optionally rewrites those lines above the early-return guard.
# Input: optional fix boolean.
# Output: list of shell bootstrap issue hash references.
sub _shell_bootstrap_issues {
    my ( $self, %args ) = @_;
    my $fix = $args{fix} ? 1 : 0;
    my $bashrc = File::Spec->catfile( $self->{paths}->home, '.bashrc' );
    my @issues;

    my $issue = $self->_bashrc_bootstrap_issue( path => $bashrc );
    if ($issue) {
        if ($fix) {
            $self->_rewrite_bashrc_dashboard_lines($bashrc);
            my $post_issue = $self->_bashrc_bootstrap_issue( path => $bashrc );
            $issue->{fixed} = $post_issue ? 0 : 1;
        }
        push @issues, $issue;
    }

    return @issues;
}

# _bashrc_bootstrap_issue(%args)
# Detects whether dashboard-managed bash bootstrap lines appear after the
# standard bash non-interactive return guard in ~/.bashrc.
# Input: bashrc path.
# Output: hash reference describing the misplaced bootstrap issue, or undef.
sub _bashrc_bootstrap_issue {
    my ( $self, %args ) = @_;
    my $path = $args{path} || die 'Missing bashrc audit path';
    return undef if !-f $path;

    my $text = $self->_slurp_text_file($path);
    my ( $guard_start, $guard_end ) = $self->_bash_noninteractive_guard_offsets($text);
    return undef if !defined $guard_end;

    my @dashboard_lines = $self->_dashboard_bashrc_lines($text);
    return undef if !@dashboard_lines;

    my $after_guard = 0;
    for my $line (@dashboard_lines) {
        my $position = index( $text, $line );
        next if $position < 0;
        if ( $position >= $guard_end ) {
            $after_guard = 1;
            last;
        }
    }
    return undef if !$after_guard;

    return {
        path          => $path,
        kind          => 'shell-bootstrap',
        current_mode  => 'after-noninteractive-return',
        expected_mode => 'before-noninteractive-return',
        problem       => 'dashboard-managed bash bootstrap is hidden behind the non-interactive return guard',
        fixed         => 0,
    };
}

# _rewrite_bashrc_dashboard_lines($path)
# Moves dashboard-managed bash bootstrap lines ahead of the standard bash
# non-interactive return guard so tmux status commands can resolve dashboard in
# non-interactive shells.
# Input: bashrc path string.
# Output: none. Dies on read or write failures.
# DD-852: the guard offsets MUST be recomputed after the dashboard lines are
# removed, not reused from before the removal. When a dashboard line sits
# BEFORE the guard in the original text, removing it shifts every later byte
# offset left - reusing the stale offsets then slices into the wrong region
# of the shortened text, corrupting the guard block itself (its closing
# "esac" was truncated to "esa" with a stray "c" spliced in elsewhere).
sub _rewrite_bashrc_dashboard_lines {
    my ( $self, $path ) = @_;
    my $text = $self->_slurp_text_file($path);
    my ( $guard_start_orig, $guard_end_orig ) = $self->_bash_noninteractive_guard_offsets($text);
    return if !defined $guard_end_orig;

    my @dashboard_lines = $self->_dashboard_bashrc_lines($text);
    return if !@dashboard_lines;

    for my $line (@dashboard_lines) {
        $text =~ s/^\Q$line\E\n?//mg;
    }

    my ( $guard_start, $guard_end ) = $self->_bash_noninteractive_guard_offsets($text);
    return if !defined $guard_end;

    my $before = substr( $text, 0, $guard_start );
    my $guard  = substr( $text, $guard_start, $guard_end - $guard_start );
    my $after  = substr( $text, $guard_end );

    $before =~ s/\s+\z//;
    my $replacement = join( "\n", @dashboard_lines ) . "\n";
    my $rewritten = q{};
    $rewritten .= $before . "\n" if length $before;
    $rewritten .= $replacement;
    $rewritten .= $guard;
    $rewritten .= $after;

    open my $write_fh, '>', $path or die "Unable to write $path: $!";
    print {$write_fh} $rewritten;
    close $write_fh or die "Unable to close $path after writing: $!";
}

# _dashboard_bashrc_lines($text)
# Extracts dashboard-managed bash bootstrap lines from one bashrc body while
# preserving their original order.
# Input: bashrc text string.
# Output: list of dashboard-managed line strings.
sub _dashboard_bashrc_lines {
    my ( $self, $text ) = @_;
    my @matches;
    for my $line ( split /\n/, defined($text) ? $text : q{} ) {
        next if !$self->_is_dashboard_bashrc_line($line);
        push @matches, $line;
    }
    return @matches;
}

# _is_dashboard_bashrc_line($line)
# Recognizes one dashboard-managed bash bootstrap line that must remain
# reachable in non-interactive shells.
# Input: one bashrc line string.
# Output: true when the line belongs to the dashboard-managed bootstrap set.
sub _is_dashboard_bashrc_line {
    my ( $self, $line ) = @_;
    return 0 if !defined $line || $line eq q{};
    return 1 if $line =~ /\Aexport PERLBREW_HOME=.*perlbrew.*\z/;
    return 1 if $line =~ /\Aexport PATH=.*perlbrew\/perls\/.*:\$PATH"?\z/;
    return 1 if $line =~ /\Aeval "\$\(".*-Mlocal::lib\)"\z/;
    return 1 if $line =~ /\Aeval "\$\(".*d2" shell bash\)"\z/;
    return 0;
}

# _bash_noninteractive_guard_offsets($text)
# Locates the standard bash non-interactive early-return guard inside one
# bashrc body.
# Input: bashrc text string.
# Output: two-element list containing the guard start and end offsets, or
#         undef values when the guard is absent.
sub _bash_noninteractive_guard_offsets {
    my ( $self, $text ) = @_;
    return ( undef, undef ) if !defined $text;
    my $guard_re = qr{
        (?:
            ^case \s+ \$- \s+ in \s* \n
            (?:
                (?! ^[ \t]* esac \s* $ )
                .*\n
            )*?
            ^[ \t]* \*i\* \) \s* ;; \s* \n
            ^[ \t]* \* \) \s* return \s* ;; \s* \n
            ^[ \t]* esac \s* \n?
        )
        |
        (?:
            ^[ \t]* \[ \s* -z \s+ "\$PS1" \s* \] \s* && \s* return \s* \n?
        )
    }xms;
    return ( undef, undef ) if $text !~ /$guard_re/;
    my $start = $-[0];
    my $end   = $+[0];
    return ( $start, $end );
}

# _slurp_text_file($path)
# Reads one UTF-8-safe text file body for doctor audits and repairs.
# Input: file path string.
# Output: complete file contents as a string.
sub _slurp_text_file {
    my ( $self, $path ) = @_;
    open my $read_fh, '<', $path or die "Unable to read $path: $!";
    local $/;
    my $text = <$read_fh>;
    close $read_fh or die "Unable to close $path after reading: $!";
    return $text;
}

# _config()
# Lazily constructs the merged runtime config loader, via the shared
# Config->for_paths classmethod (DD-763) both Housekeeper and Doctor use.
# Input: none.
# Output: Developer::Dashboard::Config object.
sub _config {
    my ($self) = @_;
    $self->{config} = Developer::Dashboard::Config->for_paths( $self->{paths} ) if !$self->{config};
    return $self->{config};
}

# _mode_octal($path)
# Returns the permission bits for one file-system entry in four-digit octal
# form, in the terms the owner-only policy understands on this platform:
# the stat mode on Unix, and the DACL-derived mode on Windows (where stat
# mode bits do not reflect ACLs). See
# Developer::Dashboard::Platform::effective_mode_octal.
# Input: file or directory path string.
# Output: four-digit octal mode string or undef when stat fails.
sub _mode_octal {
    my ($path) = @_;
    return effective_mode_octal($path);
}

# _ssl_certificate_issues(%args)
# Reports on the active SSL certificate's remaining validity, so a long-running
# server whose certificate expires under it is flagged before it fails silently -
# regeneration only happens inside generate_self_signed_cert, which runs when the
# web server STARTS, so an already-running instance never re-enters it (DD-651).
# A certificate that does not exist raises nothing: that is the normal,
# SSL-never-used state, matching _audit_root's own idiom for an absent root
# (exists => 0, issue_count => 0) rather than a failure to inspect. A certificate
# that IS present but cannot be parsed is the case this project's "a checker that
# cannot look must not report clean" rule actually protects, and is reported
# distinctly from valid, near-expiry and expired.
# Input: optional now (epoch seconds, for testability) and warn_days (default 30).
# Output: list of zero or one issue hashrefs.
sub _ssl_certificate_issues {
    my ( $self, %args ) = @_;
    my $now = $args{now};
    $now = time if !$now;
    my $warn_days =
      defined $args{warn_days} ? $args{warn_days} : $self->_config->ssl_warn_days;

    my $cert_dir = File::Spec->catdir( $self->{paths}->home_runtime_path, 'certs' );
    my $cert_file = File::Spec->catfile( $cert_dir, 'server.crt' );

    return () if !-f $cert_file;

    # DD-670: guard $? before the subprocess call below sets it, so a caller
    # further up the stack that reads $? afterward is never misled by this
    # sub's own openssl invocation.
    local $?;
    # Issue 872 (seat 2): the openssl binary is a hard runtime
    # dependency of this check, so it is probed before any
    # certificate judgement: a binary that is missing or cannot
    # be run is reported as the problem itself, in the check's
    # own words, and a valid certificate is never blamed for it.
    my ( undef, undef, $probe_exit ) = capture {
        system( 'openssl', 'version' );
    };
    if ( $probe_exit == -1 ) {
        return (
            {
                kind     => 'certificate',
                severity => 'unknown',
                path     => $cert_file,
                detail   => "openssl is required to check the certificate at $cert_file, but the openssl binary is missing or could not be run - cannot determine expiry",
            }
        );
    }
    if ( $probe_exit & 127 ) {
        return (
            {
                kind     => 'certificate',
                severity => 'unknown',
                path     => $cert_file,
                detail   => "openssl is required to check the certificate at $cert_file, but the openssl binary was killed by signal " . ( $probe_exit & 127 ) . " when run - cannot determine expiry",
            }
        );
    }
    if ( $probe_exit != 0 ) {
        return (
            {
                kind     => 'certificate',
                severity => 'unknown',
                path     => $cert_file,
                detail   => "openssl is required to check the certificate at $cert_file, but the openssl binary failed when run (exit status " . ( $probe_exit >> 8 ) . ") - cannot determine expiry",
            }
        );
    }
    my ( $stdout, $stderr, $exit ) = capture {
        system( 'openssl', 'x509', '-in', $cert_file, '-noout', '-startdate', '-enddate' );
    };
    if ( $exit != 0 ) {
        return (
            {
                kind     => 'certificate',
                severity => 'unknown',
                path     => $cert_file,
                detail   => "certificate at $cert_file could not be parsed - cannot determine expiry",
            }
        );
    }

    my $not_after_epoch = _ssl_parse_enddate($stdout);
    if ( !defined $not_after_epoch ) {
        # Issue 872 (seat 5a): openssl answered with exit 0 but
        # printed an enddate this parser cannot read. Silence
        # from a checker that could not look is the defect; the
        # report is cannot-look, like the nonzero-exit shape.
        return (
            {
                kind     => 'certificate',
                severity => 'unknown',
                path     => $cert_file,
                detail   => "certificate at $cert_file has an expiry openssl printed in a form that could not be read - cannot determine expiry",
            }
        );
    }

    # Issue 872 (seat 5, F6): a certificate whose validity has
    # not begun is its own failure, judged from the startdate,
    # never a near-expiry warning.
    my $not_before_epoch = _ssl_parse_startdate($stdout);
    if ( defined $not_before_epoch && $now < $not_before_epoch ) {
        return (
            {
                kind     => 'certificate',
                severity => 'failure',
                path     => $cert_file,
                detail   => "certificate at $cert_file is not yet valid",
            }
        );
    }

    # Issue 872 (seat 5b): expiry is judged on the epochs
    # themselves - notAfter is the first invalid moment, so
    # now >= notAfter is expired, from the first second of
    # expiry, not only once a whole day has passed.
    if ( $now >= $not_after_epoch ) {
        return (
            {
                kind     => 'certificate',
                severity => 'failure',
                path     => $cert_file,
                detail   => sprintf(
                    'certificate at %s expired %d day(s) ago',
                    $cert_file, int( ( $now - $not_after_epoch ) / 86_400 )
                ),
            }
        );
    }

    my $days_remaining = int( ( $not_after_epoch - $now ) / 86_400 );

    return () if $days_remaining > $warn_days;

    return (
        {
            kind     => 'certificate',
            severity => 'warning',
            path     => $cert_file,
            detail   => sprintf(
                'certificate at %s expires in %d day(s)', $cert_file, $days_remaining
            ),
        }
    );
}

# _ssl_parse_enddate($openssl_output)
# Parses the epoch seconds out of `openssl x509 -noout -enddate`'s
# "notAfter=Mon DD HH:MM:SS YYYY GMT" line. The certificate this project generates
# is always GMT (openssl's own default for -enddate), so no timezone offset is
# applied - unlike Collector.pm's log-timestamp parser, which handles arbitrary
# offsets because log lines are not.
# Input: the command's stdout string.
# Output: epoch seconds, or undef if the line does not match.
sub _ssl_parse_enddate {
    my ($output) = @_;
    return undef
      if $output !~
      /notAfter=(\w+)\s+(\d+)\s+(\d+):(\d+):(\d+)\s+(\d+)\s+GMT/;
    my ( $month_name, $day, $hour, $minute, $second, $year ) =
      ( $1, $2, $3, $4, $5, $6 );
    my %month_index = (
        Jan => 0, Feb => 1, Mar => 2,  Apr => 3,  May => 4,  Jun => 5,
        Jul => 6, Aug => 7, Sep => 8,  Oct => 9,  Nov => 10, Dec => 11,
    );
    my $month = $month_index{$month_name};
    return undef if !defined $month;
    return timegm( $second, $minute, $hour, $day, $month, $year );
}

# _ssl_parse_startdate($openssl_output)
# Parses the epoch seconds out of the "notBefore=" line of the
# same openssl output _ssl_parse_enddate reads, so the
# certificate check can judge a certificate whose validity has
# not begun (issue 872, seat 5 F6).
# Input: the command's stdout string.
# Output: epoch seconds, or undef if the line does not match.
sub _ssl_parse_startdate {
    my ($output) = @_;
    return undef
      if $output !~
      /notBefore=(\w+)\s+(\d+)\s+(\d+):(\d+):(\d+)\s+(\d+)\s+GMT/;
    my ( $month_name, $day, $hour, $minute, $second, $year ) =
      ( $1, $2, $3, $4, $5, $6 );
    my %month_index = (
        Jan => 0, Feb => 1, Mar => 2,  Apr => 3,  May => 4,  Jun => 5,
        Jul => 6, Aug => 7, Sep => 8,  Oct => 9,  Nov => 10, Dec => 11,
    );
    my $month = $month_index{$month_name};
    return undef if !defined $month;
    return timegm( $second, $minute, $hour, $day, $month, $year );
}

# _legacy_page_name_issues(%args)
# Issue 660: standing Latin-1/CP1252 saved page names. Michael ruled
# rescue; Ryan ruled the shape - doctor explicit only. An audit names
# each legacy page and renames nothing; --fix renames it to the exact
# UTF-8 spelling of its CP1252 reading (CP1252, never Latin-1, so the
# quotes and euro in 0x80-0x9F survive as themselves, not controls).
# Listing and opening never rename silently: this is the only road.
# Disk preservation is absolute. A collision with a standing twin -
# judged after NFC, so an NFD twin is a collision, not a fork - is
# refused with both files untouched; a byte CP1252 does not define is
# refused and named; a target the filesystem cannot hold whole (over
# 255 bytes) or the page id rules reject is refused, never rescued
# into an unopenable name. The rename itself is link plus unlink, so
# it cannot clobber anything that appeared after the check, and the
# inode, mode and content bytes are the same file throughout.
# Scope is the dashboards roots the store reads (the bookmarks root
# when set, every layered root otherwise), nested files included.
# The static public tree inside a root is not pages and already
# serves its legacy assets, so it is never walked; a marked staging
# home is pruned whole by its marker content, as the store prunes it;
# symlinks are never renamed into pages. A valid UTF-8 name, mojibake
# included, is not legacy and stands. Byte filenames exist only on
# POSIX byte filesystems: Windows and macOS Unicode filesystems
# cannot stage them, so there is nothing to rescue there.
# Names in the report are escaped ASCII, never the raw bytes: a
# doctor report that dies encoding the very names it must name would
# be worse than the defect.
# Input: optional fix boolean.
# Output: list of legacy page issue hash references, one per file.
sub _legacy_page_name_issues {
    my ( $self, %args ) = @_;
    return () if $^O eq 'MSWin32' || $^O eq 'darwin';
    my $fix = $args{fix} ? 1 : 0;
    my %seen;
    my @issues;
    for my $root ( $self->{paths}->dashboards_roots ) {
        next if !$root || $seen{$root}++ || !-d $root;
        $self->_legacy_walk( $root, '', $fix, \@issues );
    }
    return @issues;
}

# _legacy_walk($dir, $prefix, $fix, $issues)
# Walks one dashboards root in raw byte names, pruning the static
# public tree at the root, marked staging homes and symlinks.
# Input: directory, relative prefix, fix boolean, issue list.
# Output: none; issues are pushed onto the list.
sub _legacy_walk {
    my ( $self, $dir, $prefix, $fix, $issues ) = @_;
    opendir my $dh, $dir or return;
    my @entries = sort grep { $_ ne '.' && $_ ne '..' } readdir $dh;
    closedir $dh;
    for my $name (@entries) {
        my $path = "$dir/$name";
        next if -l $path;
        my $rel = $prefix eq '' ? $name : "$prefix/$name";
        if ( -d $path ) {
            next if $prefix eq '' && $name eq 'public';
            my $marker = "$path/.dd-staging-home";
            if ( -f $marker ) {
                # A marker that stands but cannot be opened may be a
                # staging home, and doctor renames, so conservative
                # wins: do not walk it at all.
                next if !open my $mfh, '<', $marker;
                local $/;
                my $content = <$mfh> // '';
                close $mfh;
                next if $content eq "staging\n";
            }
            $self->_legacy_walk( $path, $rel, $fix, $issues );
            next;
        }
        next if !-f $path;
        my $issue = $self->_legacy_page_issue( $dir, $name, $rel, \@entries, $fix );
        push @{$issues}, $issue if $issue;
    }
    return;
}

# _legacy_page_issue($dir, $name, $rel, $siblings, $fix)
# Judges one regular file's byte name: nothing for a valid UTF-8
# name, a named refusal for an undefined CP1252 byte, an unholdable
# or invalid target or a collision, and on --fix the no-clobber
# rename to UTF-8. A legacy-encoded directory component is refused
# named rather than guessed at: renaming a directory under standing
# pages is its own decision.
# Input: directory, byte basename, byte relative path, sibling names,
#        fix boolean.
# Output: issue hash reference, or undef when the name is not legacy.
sub _legacy_page_issue {
    my ( $self, $dir, $name, $rel, $siblings, $fix ) = @_;
    my ($prefix) = $rel =~ m{\A(.*)/[^/]+\z};
    my $legacy_dir = defined $prefix && !defined _utf8_text($prefix);
    # An ASCII page under a legacy directory is just as invisible
    # as a legacy filename; it must be named, never silent.
    return undef if !$legacy_dir && defined _utf8_text($name);
    my $issue = {
        kind    => 'legacy-page-name',
        path    => _reportable_path("$dir/$name"),
        page    => _escaped_bytes($rel),
        fixed   => 0,
    };
    if ($legacy_dir) {
        $issue->{problem} = 'legacy-encoded directory component; refused, file untouched';
        return $issue;
    }
    if ( index( $rel, '\\' ) >= 0 ) {
        # Listing reads a backslash as a separator, so a rescued
        # spelling would still be unlisted: refuse, never claim fixed.
        $issue->{problem} = 'name carries a backslash listing reads as a separator; refused, file untouched';
        return $issue;
    }
    my $text = eval { decode( 'cp1252', $name, FB_CROAK | LEAVE_SRC ) };
    if ( !defined $text ) {
        $issue->{problem} = 'name carries a byte undefined in CP1252; refused, file untouched';
        return $issue;
    }
    $text = NFC($text);
    my $target = encode( 'UTF-8', $text );
    if ( length($target) > 255 ) {
        $issue->{problem} = 'UTF-8 name too long, exceeds the 255 byte component limit; refused, file untouched';
        return $issue;
    }
    my $target_rel = defined $prefix ? "$prefix/$target" : $target;
    require Developer::Dashboard::PageStore;
    my $store = $self->{_legacy_store}
      ||= Developer::Dashboard::PageStore->new( paths => $self->{paths} );
    my $validated = eval { $store->_validated_page_id($target_rel) };
    if ( !defined $validated || $validated ne $target_rel ) {
        $issue->{problem} = 'UTF-8 name is an invalid page id (trailing or leading whitespace, controls or structure); refused, file untouched';
        return $issue;
    }
    for my $sibling ( @{$siblings} ) {
        next if $sibling eq $name;
        my $sibling_text = _utf8_text($sibling);
        next if !defined $sibling_text;
        next if NFC($sibling_text) ne $text;
        $issue->{problem} = 'collision: a standing UTF-8 twin already holds this name after normalisation; refused, both files untouched';
        return $issue;
    }
    $issue->{rescued_name} = $text;
    $issue->{problem} = 'legacy Latin-1/CP1252 page name, invisible in listing until rescued';
    return $issue if !$fix;
    if ( !link "$dir/$name", "$dir/$target" ) {
        $issue->{problem} = "rescue rename refused by the filesystem: $!; file untouched";
        return $issue;
    }
    if ( !unlink "$dir/$name" ) {
        # Both spellings now hold the one inode; say so plainly
        # rather than claiming a clean rescue.
        $issue->{problem} = "rescued name linked but the legacy spelling would not unlink: $!";
        return $issue;
    }
    $issue->{fixed} = 1;
    return $issue;
}

# _utf8_text($bytes)
# Decodes byte string as strict UTF-8 without consuming the source.
# Input: byte string. Output: text, or undef when not UTF-8.
sub _utf8_text {
    my ($bytes) = @_;
    return eval { decode( 'UTF-8', $bytes, FB_CROAK | LEAVE_SRC ) };
}

# _escaped_bytes($bytes)
# Spells a byte string as findable ASCII: printable ASCII stands,
# every other byte is named as a backslash-x escape, so a JSON report
# can carry a name no UTF-8 encoder could.
# Input: byte string. Output: ASCII string.
sub _escaped_bytes {
    my ($bytes) = @_;
    $bytes =~ s/([\\\x00-\x1f\x7f-\xff])/sprintf '\\x%02X', ord $1/ge;
    return $bytes;
}

# _reportable_path($path)
# A path as a report may carry it: itself when it is UTF-8, escaped
# ASCII when its bytes are not.
# Input: path string. Output: reportable string.
sub _reportable_path {
    my ($path) = @_;
    return defined _utf8_text($path) ? $path : _escaped_bytes($path);
}


1;

__END__

=head1 NAME

Developer::Dashboard::Doctor - runtime permission doctor for Developer Dashboard

=head1 SYNOPSIS

  my $doctor = Developer::Dashboard::Doctor->new(paths => $paths);
  my $report = $doctor->run(fix => 1);

=head1 DESCRIPTION

This module audits the current home runtime and any older dashboard roots that
still exist in the user's home directory, checking that directories are
owner-only, that files are readable only by the owner unless they are meant
to stay owner-executable, and that staged dashboard-managed helpers under
F<~/.developer-dashboard/cli/dd/> still match the currently shipped helper
assets.

=head1 METHODS

=head2 new, run

Construct the doctor service and audit the known dashboard roots.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This module audits and optionally repairs runtime permissions. It checks the home runtime and older dashboard roots for owner-only directory and file modes, inspects staged dashboard-managed helpers for missing or stale helper drift, applies the expected C<0700>/C<0600> policy where needed, restages helpers through the managed helper path when possible, and returns a structured report that the CLI can print or act on.

=head1 WHY IT EXISTS

It exists because runtime security should be inspectable and fixable from inside the product instead of depending on a manual shell checklist. That gives users and tests one trusted place to check whether the dashboard runtime is private enough.

=head1 WHEN TO USE

Use this file when changing the runtime permission policy, the report format for C<d2 doctor>, or the set of files and directories that should be audited and repaired.

=head1 HOW TO USE

Construct it with the active path registry, call C<run(fix =E<gt> 0)> to audit or C<run(fix =E<gt> 1)> to repair, and let the CLI wrapper render the resulting report. Site-specific doctor hooks should remain in the command hook layer, not inside this module.

=head1 WHAT USES IT

It is used by the C<d2 doctor> helper, by security and integration tests, and by contributors verifying that init/update paths do not leave insecure runtime permissions behind.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::Doctor -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/00-load.t t/21-refactor-coverage.t

Run the focused regression tests that most directly exercise this module's behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.


=for comment FULL-POD-DOC END

=cut
