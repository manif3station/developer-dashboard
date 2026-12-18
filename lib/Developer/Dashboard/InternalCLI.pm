package Developer::Dashboard::InternalCLI;

use strict;
use warnings;

our $VERSION = '6.59';

use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Spec;
use Time::HiRes qw(sleep);

our $MODULE_SOURCE_PATH = File::Spec->rel2abs(__FILE__);

# helper_names()
# Returns the built-in private helper command names that dashboard manages.
# Input: none.
# Output: ordered list of helper command name strings.
sub helper_names {
    return qw(
      jq yq tomq propq iniq csvq xmlq
      of open-file workspace file files path paths ps1
      encode decode indicator collector config auth api ask init cpan page action docker serve stop restart log shell doctor housekeeper skills which upgrade
      complete
    );
}

# helper_aliases()
# Returns the compatibility alias map for renamed helper commands.
# Input: none.
# Output: hash reference mapping older names to current helper names.
sub helper_aliases {
    return {
        pjq   => 'jq',
        pyq   => 'yq',
        ptomq => 'tomq',
        pjp   => 'propq',
        skill => 'skills',
        logs  => 'log',
    };
}

# canonical_helper_name($name)
# Normalizes one helper command name to the current built-in helper name.
# Input: helper command string.
# Output: canonical helper name string or empty string when unsupported.
sub canonical_helper_name {
    my ($name) = @_;
    return '' if !defined $name || $name eq '';
    my %allowed = map { $_ => 1 } helper_names();
    return $name if $allowed{$name};
    my $aliases = helper_aliases();
    return $aliases->{$name} || '';
}

# helper_path(%args)
# Resolves one private helper executable path under the home runtime DD helper
# namespace root.
# Input: path registry object plus helper command name.
# Output: helper file path string.
sub helper_path {
    my (%args) = @_;
    my $paths = $args{paths} || die 'Missing paths registry';
    my $name  = canonical_helper_name( $args{name} );
    die "Unsupported helper command '$args{name}'" if $name eq '';
    return File::Spec->catfile( _helper_install_root($paths), $name );
}

# dashboard_core_path(%args)
# Resolves the shared staged _dashboard-core helper path under the home runtime
# DD helper namespace root.
# Input: path registry object.
# Output: _dashboard-core helper file path string.
sub dashboard_core_path {
    my (%args) = @_;
    my $paths = $args{paths} || die 'Missing paths registry';
    return File::Spec->catfile( _helper_install_root($paths), '_dashboard-core' );
}

# helper_content($name)
# Loads one shipped private helper executable source body from the helper asset
# directory.
# Input: canonical helper command name.
# Output: full executable source text string.
sub helper_content {
    my ($name) = @_;
    $name = $name eq '_dashboard-core' ? $name : canonical_helper_name($name);
    die "Unsupported helper command '$name'" if $name eq '';
    my $path = _helper_asset_path($name);
    # Issue 573: no shipped asset - an unmanaged staged helper
    # standing where the fallback would be included - dies naming
    # the helper an operator has to fix, never an empty path, and
    # the operator body is never handed back as the asset.
    die "Unable to run the built-in helper '$name': no shipped $name asset stands\n"
      if !defined $path || $path eq '' || !-f $path;
    open my $fh, '<:raw', $path or die "Unable to read the shipped $name asset $path: $!";
    my $content = do { local $/; <$fh> };
    close $fh or die "Unable to close $path: $!";
    return $content;
}

# ensure_helpers(%args)
# Seeds the built-in private helper executables into the home runtime DD helper
# namespace root.
# Input: path registry object plus optional helper names to skip.
# Output: array reference of written helper file paths.
sub ensure_helpers {
    my (%args) = @_;
    my $paths = $args{paths} || die 'Missing paths registry';
    my %skip = map { $_ => 1 } grep { defined $_ && $_ ne '' } @{ $args{skip_names} || [] };

    my @written;
    $paths->ensure_dir( _helper_parent_root($paths) );
    $paths->ensure_dir( _helper_install_root($paths) );
    my $core_target = File::Spec->catfile( _helper_install_root($paths), '_dashboard-core' );
    if ( _stage_managed_helper( paths => $paths, name => '_dashboard-core', target => $core_target ) ) {
        $paths->secure_file_permissions( $core_target, executable => 1 );
    }

    for my $name ( helper_names() ) {
        next if $skip{$name};
        my $target = helper_path( paths => $paths, name => $name );
        next if !_stage_managed_helper( paths => $paths, name => $name, target => $target );
        $paths->secure_file_permissions( $target, executable => 1 );
        push @written, $target;
    }

    _remove_retired_managed_helper(
        paths => $paths,
        name  => 'skill',
    );
    _remove_legacy_managed_flat_helpers( paths => $paths );

    return \@written;
}

# ensure_dashboard_core(%args)
# Stages only the shared _dashboard-core helper under the managed DD helper
# namespace root.
# Input: path registry object.
# Output: array reference containing the core helper path when written, or an
# empty array reference when it was already current or intentionally deferred.
sub ensure_dashboard_core {
    my (%args) = @_;
    my $paths = $args{paths} || die 'Missing paths registry';
    my @written;
    $paths->ensure_dir( _helper_parent_root($paths) );
    $paths->ensure_dir( _helper_install_root($paths) );
    my $core_target = dashboard_core_path( paths => $paths );
    if ( _managed_helper_file_current( $core_target, '_dashboard-core' ) ) {
        _repair_managed_helper_executable( $paths, $core_target );
    }
    elsif ( _stage_managed_helper( paths => $paths, name => '_dashboard-core', target => $core_target ) ) {
        $paths->secure_file_permissions( $core_target, executable => 1 );
        push @written, $core_target;
    }
    return \@written;
}

# ensure_helper(%args)
# Stages one dashboard-managed helper, plus the shared _dashboard-core runtime
# when the helper delegates through it, without refreshing every helper on the
# hot command path.
# Input: path registry object plus helper command name.
# Output: array reference of helper file paths written during this focused sync.
sub ensure_helper {
    my (%args) = @_;
    my $paths = $args{paths} || die 'Missing paths registry';
    my $name  = canonical_helper_name( $args{name} );
    die "Unsupported helper command '$args{name}'" if $name eq '';

    my @written;
    $paths->ensure_dir( _helper_parent_root($paths) );
    $paths->ensure_dir( _helper_install_root($paths) );

    if ( _helper_uses_dashboard_core($name) ) {
        my $core_target = dashboard_core_path( paths => $paths );
        if ( _managed_helper_file_current( $core_target, '_dashboard-core' ) ) {
            _repair_managed_helper_executable( $paths, $core_target );
        }
        elsif ( _stage_managed_helper( paths => $paths, name => '_dashboard-core', target => $core_target ) ) {
            $paths->secure_file_permissions( $core_target, executable => 1 );
            push @written, $core_target;
        }
    }

    my $target = helper_path( paths => $paths, name => $name );
    require Developer::Dashboard::Platform;
    # On Windows an already-managed helper is left as it is on this hot path,
    # but the retired and legacy flat helper cleanup below must still run, as
    # it does on every other platform.
    my $keep_existing = 0;
    if ( Developer::Dashboard::Platform::is_windows() && _helper_uses_dashboard_core($name) && -f $target ) {
        open my $existing_fh, '<:raw', $target or die "Unable to read $target: $!";
        my $existing = do { local $/; <$existing_fh> };
        close $existing_fh or die "Unable to close $target: $!";
        $keep_existing = 1 if _is_dashboard_managed_helper( $existing, $name );
    }
    if ( !$keep_existing && _managed_helper_file_current( $target, $name ) ) {
        _repair_managed_helper_executable( $paths, $target );
    }
    elsif ( !$keep_existing && _stage_managed_helper( paths => $paths, name => $name, target => $target ) ) {
        $paths->secure_file_permissions( $target, executable => 1 );
        push @written, $target;
    }

    _remove_retired_managed_helper(
        paths => $paths,
        name  => 'skill',
    );
    _remove_legacy_managed_flat_helpers( paths => $paths );

    return \@written;
}

# _repair_managed_helper_executable($paths, $target)
# Restores the executable bit of one dashboard-managed helper already
# proven managed and current by its caller (issue 573). Current by
# content was the whole staging test, so a helper stripped of its bit
# was repaired by nobody, refused by the switchboard runnable test,
# and a project shadow ran in the built-in's place on a healthy home.
# Only a managed file reaches here - a user-owned target is never
# chmodded - and only off Windows, which runs a shebang without a bit
# and where securing is an icacls read, never a hot-path cost.
# Input: path registry and managed helper target path.
# Output: boolean true when a repair was attempted.
sub _repair_managed_helper_executable {
    my ( $paths, $target ) = @_;
    return 0 if !defined $target || !-f $target || -x $target;
    require Developer::Dashboard::Platform;
    return 0 if Developer::Dashboard::Platform::is_windows();
    $paths->secure_file_permissions( $target, executable => 1 );
    return 1;
}

# _stage_managed_helper(%args)
# Writes one dashboard-managed helper file only when the existing target is
# absent or already owned by the dashboard runtime.
# Input: path registry, helper name, and target path.
# Output: boolean true when the helper was written or updated, false when a
# user-owned existing target was preserved or when the file already matched.
sub _stage_managed_helper {
    my (%args) = @_;
    my $target = $args{target} || die 'Missing helper target';
    my $name   = $args{name}   || die 'Missing helper name';
    # Issue 573: a standing unmanaged or non-regular target is
    # preserved before any asset content is read, so dispatch - not
    # helper_content - delivers the verdict where no shipped asset
    # stands, and an operator body is never read as the asset.
    if ( -e $target ) {
        return 0 if !-f $target;
        return 0 if ( -s $target ) != 0 && !_staged_helper_is_managed( $target, $name );
    }
    my $content = _managed_helper_content($name);

    if ( -e $target ) {
        return 0 if !-f $target;
        if ( ( -s $target ) == 0 && _is_managed_helper_target( $args{paths}, $target ) ) {
            _write_helper_atomically( $target, $content );
            return 1;
        }
        open my $existing_fh, '<:raw', $target or die "Unable to read $target: $!";
        my $existing = do { local $/; <$existing_fh> };
        close $existing_fh or die "Unable to close $target: $!";
        return 0 if !_is_dashboard_managed_helper( $existing, $name );
        require Developer::Dashboard::SeedSync;
        if ( Developer::Dashboard::SeedSync::same_content_md5( $existing, $content ) ) {
            _repair_managed_helper_executable( $args{paths}, $target );
            return 0;
        }
        return 0 if _should_defer_windows_helper_refresh( $name, $target );
    }

    _write_helper_atomically( $target, $content );
    return 1;
}

# _should_defer_windows_helper_refresh($name, $target)
# Skips replacing a Windows helper file that is actually locked by a live
# process. The shared staged _dashboard-core helper is probed with a
# rename aside and back: a rename that fails means the file cannot be
# replaced right now, so the refresh is deferred; a rename that succeeds
# proves the file is not locked and the restage proceeds. The currently
# running wrapper helper is also preserved until the next refresh pass.
# Input: helper name string and final helper target path.
# Output: boolean true when the Windows helper refresh should be deferred.
sub _should_defer_windows_helper_refresh {
    my ( $name, $target ) = @_;
    require Developer::Dashboard::Platform;
    return 0 if !Developer::Dashboard::Platform::is_windows();
    return _helper_file_is_locked($target) if defined $name && $name eq '_dashboard-core';
    return _running_helper_matches_target($target);
}

# _helper_file_is_locked($target)
# Probes whether a helper file is currently locked by a live process by
# attempting the exact operation a restage needs: renaming it aside and
# back. On Windows a file held by a running process cannot be renamed, so
# a failed rename means the file must not be replaced; a successful rename
# aside and back proves it can. The probe restores the file immediately,
# and dies loudly if the restore itself fails rather than leaving the
# helper missing.
# Input: helper target path.
# Output: boolean true when the file is locked and must not be replaced.
sub _helper_file_is_locked {
    my ($target) = @_;
    return 0 if !defined $target || $target eq '' || !-e $target;
    my $probe = $target . '.lockprobe.' . $$ . '.' . int( rand(1_000_000) );
    return 1 if !_rename_path( $target, $probe );
    if ( !_rename_path( $probe, $target ) ) {
        die "Unable to restore $target after Windows helper lock probe: $!";
    }
    return 0;
}

# _running_helper_matches_target($target)
# Detects whether one helper target resolves to the same path as the currently
# running staged helper process so Windows helper refresh can avoid replacing a
# locked executable in place.
# Input: helper target path.
# Output: boolean true when the target is the active running helper.
sub _running_helper_matches_target {
    my ($target) = @_;
    return 0 if !defined $target || $target eq '';
    my $running = $ENV{DEVELOPER_DASHBOARD_RUNNING_HELPER};
    return 0 if !defined $running || $running eq '';
    return _normalized_helper_path($running) eq _normalized_helper_path($target) ? 1 : 0;
}

# _normalized_helper_path($path)
# Canonicalizes one helper path for Windows-safe same-file comparisons between
# the running helper environment marker and staged helper targets.
# Input: helper path string.
# Output: normalized lower-cased helper path string.
sub _normalized_helper_path {
    my ($path) = @_;
    return '' if !defined $path || $path eq '';
    my $resolved = eval { abs_path($path) };
    $path = defined $resolved ? $resolved : $path;
    $path = File::Spec->canonpath($path);
    return lc $path;
}

# _write_helper_atomically($target, $content)
# Writes one managed helper body through a temporary file and atomic rename so
# concurrent dashboard processes do not expose partial private helper files.
# Input: final helper target path and full helper source text string.
# Output: true after the new helper body is fully in place.
sub _write_helper_atomically {
    my ( $target, $content ) = @_;
    my $temp = $target . '.tmp.' . $$ . '.' . int( rand(1_000_000) );
    open my $fh, '>:raw', $temp or die "Unable to write $temp: $!";
    print {$fh} $content;
    close $fh or die "Unable to close $temp: $!";
    _replace_helper_file( $temp, $target );
    return 1;
}

# _replace_helper_file($source, $target)
# Replaces one staged helper file with a prepared temporary payload, including
# the Windows retry path needed when rename cannot overwrite an existing file.
# Input: temporary helper path and final helper target path.
# Output: true after the helper file is fully in place.
sub _replace_helper_file {
    my ( $source, $target ) = @_;
    return 1 if _rename_path( $source, $target );

    my $error = $!;
    require Developer::Dashboard::Platform;
    if ( Developer::Dashboard::Platform::is_windows() && -e $target && !-d $target ) {
        # A directory target cannot be unlinked for the retry: report the
        # rename failure (and clean up the temp file below) instead of dying
        # on the unlink with a misleading "Unable to remove ... Is a directory".
        _unlink_path($target)
          or die "Unable to remove $target before Windows helper replace retry: $!";
        sleep 0.05;
        return 1 if _rename_path( $source, $target );
        $error = $!;
    }

    _unlink_path($source) if -e $source;
    die "Unable to rename $source to $target: $error";
}

# _rename_path($source, $target)
# Wraps rename so helper-staging tests can simulate Windows replacement
# failures without overriding Perl's global rename behavior.
# Input: source helper path and destination helper path.
# Output: true when the rename succeeds, false otherwise.
sub _rename_path {
    my ( $source, $target ) = @_;
    return rename $source, $target;
}

# _unlink_path($path)
# Wraps unlink so helper-staging tests can observe cleanup and replacement
# retries without mutating the global filesystem behavior.
# Input: one filesystem path string.
# Output: true when the path was removed, false otherwise.
sub _unlink_path {
    my ($path) = @_;
    return unlink $path;
}

# _remove_retired_managed_helper(%args)
# Removes one no-longer-supported dashboard-managed helper from the staged home
# runtime when the target is still owned by dashboard.
# Input: path registry object plus retired helper name.
# Output: boolean true when a managed legacy helper was removed, false
# otherwise.
sub _remove_retired_managed_helper {
    my (%args) = @_;
    my $paths = $args{paths} || die 'Missing paths registry';
    my $name  = $args{name}  || die 'Missing retired helper name';
    my $target = File::Spec->catfile( _helper_install_root($paths), $name );
    return 0 if !-e $target;
    return 0 if !-f $target;
    open my $fh, '<:raw', $target or die "Unable to read $target: $!";
    my $content = do { local $/; <$fh> };
    close $fh or die "Unable to close $target: $!";
    return 0 if !_is_dashboard_managed_helper( $content, $name );
    unlink $target or die "Unable to remove retired helper $target: $!";
    return 1;
}

# _remove_legacy_managed_flat_helpers(%args)
# Removes dashboard-managed legacy helper files that used to live directly under
# the home runtime cli root before helpers moved under cli/dd/.
# Input: path registry object.
# Output: array reference of removed legacy helper path strings.
sub _remove_legacy_managed_flat_helpers {
    my (%args) = @_;
    my $paths = $args{paths} || die 'Missing paths registry';
    my $parent = _helper_parent_root($paths);
    my @removed;
    for my $name ( '_dashboard-core', helper_names() ) {
        my $target = File::Spec->catfile( $parent, $name );
        next if !-e $target || !-f $target;
        open my $fh, '<:raw', $target or die "Unable to read $target: $!";
        my $content = do { local $/; <$fh> };
        close $fh or die "Unable to close $target: $!";
        next if !_is_dashboard_managed_helper( $content, $name );
        unlink $target or die "Unable to remove legacy managed helper $target: $!";
        push @removed, $target;
    }
    return \@removed;
}

# _managed_helper_content($name)
# Returns the staged helper body with a dashboard ownership marker injected
# after any shebang line.
# Input: canonical helper command name.
# Output: helper source text string.
sub _managed_helper_content {
    my ($name) = @_;
    my $content = helper_content($name);
    if ( _helper_uses_dashboard_core($name) ) {
        my $legacy_block = <<'BLOCK';
my $command = basename($0);
my $core = File::Spec->catfile( $Bin, '_dashboard-core' );
exec { $^X } $^X, $core, $command, @ARGV;
die "Unable to exec $core for $command: $!";
BLOCK
        my $managed_block = <<"BLOCK";
my \$command = '$name';
my \$core = File::Spec->catfile( \$Bin, '_dashboard-core' );
my \$running_helper = eval { require Cwd; Cwd::abs_path(\$0) } || \$0;
\$ENV{DEVELOPER_DASHBOARD_RUNNING_HELPER} ||= \$running_helper;
if (is_windows()) {
    eval {
        require Developer::Dashboard::InternalCLI;
        my \$shipped_core = Developer::Dashboard::InternalCLI::_helper_asset_path('_dashboard-core');
        \$core = \$shipped_core if defined \$shipped_core && \$shipped_core ne q{} && -f \$shipped_core;
        1;
    } or do {
        # Keep the staged sibling core path when the shipped helper asset is unavailable.
    };
}
if ( !defined \$ENV{DEVELOPER_DASHBOARD_REPO_LIB} || \$ENV{DEVELOPER_DASHBOARD_REPO_LIB} eq q{} ) {
    for my \$inc (\@INC) {
        next if !defined \$inc || \$inc eq q{};
        my \$candidate = File::Spec->catfile( \$inc, 'Developer', 'Dashboard.pm' );
        if ( -f \$candidate ) {
            \$ENV{DEVELOPER_DASHBOARD_REPO_LIB} = \$inc;
            last;
        }
    }
}
my \@command = ( \$^X, \$core, \$command, \@ARGV );
if (is_windows()) {
    system \@command;
    my \$status = \$?;
    my \$exit_code = \$status > 255 ? \$status >> 8 : \$status;
    exit \$exit_code;
}
exec { \$^X } \@command;
die "Unable to exec \$core for \$command: \$!";
BLOCK
        $content =~ s/use File::Basename qw\(basename\);\n//;
        $content =~ s/use Developer::Dashboard::Platform qw\(is_windows\);\n//g;
        $content =~ s/use File::Spec;\nuse FindBin qw\(\$Bin\);\n/use File::Spec;\nuse FindBin qw(\$Bin);\nuse Developer::Dashboard::Platform qw(is_windows);\n/;
        $content =~ s/\Q$legacy_block\E/$managed_block/;
        $content =~ s/my \$command = '[^']+';\nmy \$core = File::Spec->catfile\( \$Bin, '_dashboard-core' \);\nmy \@command = \( \$\^X, \$core, \$command, \@ARGV \);\nif \(is_windows\(\)\) \{\n    system \@command;\n    my \$status = \$\?;\n    my \$exit_code = \$status > 255 \? \$status >> 8 : \$status;\n    exit \$exit_code;\n\}\nexec \{ \$\^X \} \@command;\ndie "Unable to exec \$core for \$command: \$!";/$managed_block/s;
    }
    my $marker  = _managed_helper_marker($name) . "\n";
    my $version_marker = _managed_helper_version_marker() . "\n";
    if ( $content =~ /\Q$marker\E/ ) {
        return $content if $content =~ /\Q$version_marker\E/;
        $content =~ s/\Q$marker\E/$marker$version_marker/;
        return $content;
    }
    if ( $content =~ /\A(#![^\n]*\n)/ ) {
        substr( $content, length($1), 0, $marker . $version_marker );
        return $content;
    }
    return $marker . $version_marker . $content;
}

# _managed_helper_marker($name)
# Returns the stable marker string used to identify dashboard-managed staged
# helper files.
# Input: helper name string.
# Output: marker comment string.
sub _managed_helper_marker {
    my ($name) = @_;
    return "# developer-dashboard-managed-helper: $name";
}

# _managed_helper_version_marker()
# Returns the stable marker string used to stamp managed helper bodies with the
# dashboard build version that generated them.
# Input: none.
# Output: marker comment string.
sub _managed_helper_version_marker {
    return "# developer-dashboard-managed-helper-version: $VERSION";
}

# _helper_uses_dashboard_core($name)
# Returns whether one staged helper is a thin wrapper that must hand a fixed
# built-in command name to the shared _dashboard-core runtime.
# Input: helper name string.
# Output: boolean true when the helper delegates into _dashboard-core.
# The complete helper belongs here: it is only a thin exec wrapper around
# the core, so on Windows bin/d2 must bypass it (a staged wrapper's exec
# hand-off silently ends the process there) and the core must be staged for
# it (on a fresh home no earlier command has staged the core yet, so the
# wrapper's exec failed to open it).
sub _helper_uses_dashboard_core {
    my ($name) = @_;
    return 0 if !defined $name || $name eq '';
    return $name =~ /\A(?:encode|decode|indicator|collector|complete|config|auth|api|ask|init|cpan|page|action|docker|serve|stop|restart|log|shell|doctor|housekeeper|skills|which)\z/ ? 1 : 0;
}

# _is_dashboard_managed_helper($content, $name)
# Detects whether an existing helper file was previously staged by dashboard,
# including older pre-marker releases that carried the built-in helper POD.
# Input: existing file content plus helper name.
# Output: boolean true when dashboard owns the target and may update it.
sub _is_dashboard_managed_helper {
    my ( $content, $name ) = @_;
    return 0 if !defined $content;
    # The ownership marker is matched against content read :raw, and a helper
    # file written in text mode carries "\r\n" line endings on Windows; the
    # "\r" before the newline would break a bare "$" anchor, so allow it.
    return 1 if $content =~ /^\Q@{[ _managed_helper_marker($name) ]}\E\r?$/m;
    if ( $name eq '_dashboard-core' ) {
        return 1
          if $content =~ /Missing built-in d2 command/
          && $content =~ /Developer::Dashboard::CLI::SeededPages/;
    }
    return 1
      if $content =~ /LAZY-THIN-CMD/
      && $content =~ /Developer Dashboard/;
    return 0;
}

# _helper_parent_root($paths)
# Returns the home runtime user CLI root that contains the dashboard-managed dd
# namespace.
# Input: path registry object.
# Output: directory path string.
sub _helper_parent_root {
    my ($paths) = @_;
    return File::Spec->catdir( $paths->home_runtime_root, 'cli' );
}

# _helper_install_root($paths)
# Returns the home runtime DD helper namespace root used for built-in helper
# staging.
# Input: path registry object.
# Output: directory path string.
sub _helper_install_root {
    my ($paths) = @_;
    return File::Spec->catdir( _helper_parent_root($paths), 'dd' );
}

# _is_managed_helper_target($paths, $target)
# Detects whether a helper target path lives under the dashboard-managed dd
# helper namespace root.
# Input: path registry object plus target path string.
# Output: boolean true when the target belongs to the managed helper root.
sub _is_managed_helper_target {
    my ( $paths, $target ) = @_;
    return 0 if !$paths || !defined $target || $target eq '';
    # Canonicalise both spellings: rel2abs can return forward slashes on
    # Windows while the managed root is a File::Spec backslash spelling, so
    # a forward-slash prefix check would never match a Windows path. The
    # match requires a separator after the root, so a sibling such as
    # "dd-evil" is never mistaken for a child of "dd".
    my $root = File::Spec->canonpath( File::Spec->rel2abs( _helper_install_root($paths) ) );
    my $path = File::Spec->canonpath( File::Spec->rel2abs($target) );
    return 1 if $path eq $root;
    return $path =~ /^\Q$root\E[\/\\]/ ? 1 : 0;
}

# _managed_helper_file_current($path, $name)
# Detects whether one staged helper file already belongs to dashboard and
# carries the current helper-version marker so the hot command path can skip a
# full helper refresh.
# Input: helper file path string and helper name string.
# Output: boolean true when the target already matches the current dashboard
# helper version marker.
sub _managed_helper_file_current {
    my ( $path, $name ) = @_;
    return 0 if !defined $path || $path eq '' || !-f $path;
    open my $fh, '<:raw', $path or die "Unable to read $path: $!";
    my $content = do { local $/; <$fh> };
    close $fh or die "Unable to close $path: $!";
    return 0 if !_is_dashboard_managed_helper( $content, $name );
    # As in _is_dashboard_managed_helper: content read :raw from a
    # text-mode-written helper carries "\r\n" on Windows, so allow the "\r".
    return $content =~ /^\Q@{[ _managed_helper_version_marker() ]}\E\r?$/m ? 1 : 0;
}

# _staged_helper_is_managed($path, $name)
# Judges whether one staged helper file is dashboard-managed at all
# (issue 573): the ownership marker, or a recognised pre-marker
# managed shape, exactly the judgement staging itself makes before
# it may touch a target. A regular file test alone was no judgement:
# staging preserves a user-owned unmarked file at the core name,
# quite rightly, and a switchboard that then execed it let an
# operator file nobody staged answer d2 auth itself. This reads
# only; it never restages, chmods or otherwise touches the file.
# Input: helper file path string and helper name string.
# Output: boolean true when the file stands and is managed.
sub _staged_helper_is_managed {
    my ( $path, $name ) = @_;
    return 0 if !defined $path || $path eq '' || !-f $path;
    open my $fh, '<:raw', $path or die "Unable to read $path: $!";
    my $content = do { local $/; <$fh> };
    close $fh or die "Unable to close $path: $!";
    return _is_dashboard_managed_helper( $content, $name ) ? 1 : 0;
}

# _core_file_mentions_command($path, $command)
# Whether one regular core file mentions one internal command in its
# text, the same advertisement judgement the supervision resolver
# makes. Input: file path and command name. Output: boolean.
sub _core_file_mentions_command {
    my ( $path, $command ) = @_;
    return 0 if !defined $path || $path eq '' || !-f $path;
    return 0 if !defined $command || $command eq '';
    open my $fh, '<:raw', $path or return 0;
    local $/;
    my $content = <$fh>;
    close $fh or return 0;
    return defined $content && $content =~ /\Q$command\E/ ? 1 : 0;
}

# _running_helper_core_path($command, $running_helper)
# Issue 573: the one judge for the core beside whatever
# DEVELOPER_DASHBOARD_RUNNING_HELPER names. An inherited environment
# variable is input, never proof of provenance: the core sets it only
# where nobody set it first and the staged wrapper exports it to
# every child, so a builder taking the _dashboard-core beside it
# unjudged spawned an unmarked operator file as the SSL backend and
# the menu worker, a fifo there hanging it. Exactly as at the
# supervision resolver, a standing core stands only where staging
# judges it managed and it advertises the command; an unmanaged
# standing name resolves to the shipped core, or dies loud naming
# the core where no shipped core advertises the command, the
# operator file untouched. An absent name keeps the standing
# beside-the-wrapper path: there is no file there for a spawn to
# run. Input: internal command and the variable's value, already
# judged present by the caller in its own words.
# Output: the core path string.
sub _running_helper_core_path {
    my ( $command, $running_helper ) = @_;
    my $core = File::Spec->catfile( dirname($running_helper), '_dashboard-core' );
    return $core if !lstat $core;
    my $managed = _staged_helper_is_managed( $core, '_dashboard-core' );
    return $core if $managed && _core_file_mentions_command( $core, $command );
    my $shipped = eval { _helper_asset_path('_dashboard-core') };
    $shipped = '' if !defined $shipped;
    return $shipped
      if File::Spec->canonpath($shipped) ne File::Spec->canonpath($core)
      && _core_file_mentions_command( $shipped, $command );
    die "Unable to run the internal command '" . ( $command || '' )
      . "': the core $core beside the running helper is no managed core file and the shipped core is not there\n"
      if !$managed && defined $command && $command ne '';
    return $core;
}

# _helper_asset_path($name)
# Resolves one private helper asset path from the repo share tree during
# development or from the installed distribution share dir after install.
# Input: canonical helper command name.
# Output: absolute helper asset file path string.
# _home_asset_stands_managed($root, $name)
# Issue 573: the staged home roots are asset candidates only so a
# checkout can bootstrap from copies dashboard itself staged. A
# regular file test alone handed the unmanaged staged helper back
# as its own shipped asset where no shipped asset stood, and the
# switchboard execed operator code through the interpreter. Repo
# and installed share roots stay trusted and unjudged.
# Input: candidate root and helper name. Output: boolean.
sub _home_asset_stands_managed {
    my ( $root, $name ) = @_;
    my %home = map { File::Spec->canonpath($_) => 1 } _home_private_cli_root_candidates();
    return 1 if !$home{ File::Spec->canonpath($root) };
    return _staged_helper_is_managed( File::Spec->catfile( $root, $name ), $name );
}

sub _helper_asset_path {
    my ($name) = @_;
    my $repo_path = File::Spec->catfile( _repo_private_cli_root(), $name );
    return $repo_path if -f $repo_path;
    for my $root ( _repo_private_cli_root_candidates() ) {
        next if !defined $root || $root eq '';
        my $candidate = File::Spec->catfile( $root, $name );
        return $candidate if -f $candidate;
    }
    if ( _module_source_looks_like_blib_build() ) {
        for my $root ( _shared_private_cli_root_candidates() ) {
            next if !defined $root || $root eq '';
            my $candidate = File::Spec->catfile( $root, $name );
            return $candidate if -f $candidate && _home_asset_stands_managed( $root, $name );
        }
    }
    my @roots = _shared_private_cli_root_candidates();
    for my $root (@roots) {
        next if !defined $root || $root eq '';
        my $candidate = File::Spec->catfile( $root, $name );
        return $candidate if -f $candidate && _home_asset_stands_managed( $root, $name );
    }
    my $shared_root = _shared_private_cli_root();
    return File::Spec->catfile( $shared_root, $name ) if !defined $shared_root;
    my $fallback = File::Spec->catfile( $shared_root, $name );
    # A standing unmanaged home file is no asset (issue 573): empty
    # makes every caller fail closed and die loud naming the helper.
    return '' if -f $fallback && !_home_asset_stands_managed( $shared_root, $name );
    return $fallback;
}

# _repo_private_cli_root()
# Resolves the repo-tree private CLI helper asset directory.
# Input: none.
# Output: absolute private helper asset directory path string.
sub _repo_private_cli_root {
    my @candidates = _repo_private_cli_root_candidates();
    for my $candidate (@candidates) {
        return $candidate if _private_cli_root_has_dashboard_core($candidate);
    }
    return $candidates[0];
}

# _repo_private_cli_root_candidates()
# Builds the ordered candidate list for repo-tree private helper asset roots
# derived from the loaded module source path.
# Input: none.
# Output: list of absolute candidate directory paths.
sub _repo_private_cli_root_candidates {
    my @candidates;
    my $module_source = _module_source_path();
    my $module_dir = dirname( File::Spec->rel2abs($module_source) );
    for my $levels_up ( 3 .. 6 ) {
        push @candidates, _abs_existing_path(
            File::Spec->rel2abs(
                File::Spec->catdir(
                    $module_dir,
                    ( File::Spec->updir ) x $levels_up,
                    'share',
                    'private-cli',
                )
            )
        );
    }
    my %seen;
    return grep { defined $_ && $_ ne '' && !$seen{$_}++ } @candidates;
}

# _module_source_path()
# Resolves the source path for the loaded InternalCLI module from %INC when
# available, otherwise falls back to __FILE__.
# Input: none.
# Output: absolute or relative module source file path string.
sub _module_source_path {
    $MODULE_SOURCE_PATH = File::Spec->rel2abs(__FILE__) if !$MODULE_SOURCE_PATH;
    return $MODULE_SOURCE_PATH;
}

# _module_source_looks_like_blib_build()
# Detects whether the loaded InternalCLI module currently comes from a blib/lib
# build tree where helper assets still live under the unpacked dist share tree.
# Input: none.
# Output: boolean true when the module source path contains a blib/lib segment.
sub _module_source_looks_like_blib_build {
    my $module_source = _module_source_path();
    return 0 if !defined $module_source || $module_source eq '';
    return $module_source =~ m{(?:^|[\\/])blib[\\/]lib(?:[\\/]|$)} ? 1 : 0;
}

# _abs_existing_path($path)
# Canonicalizes one existing filesystem path when possible without warning on
# missing candidates. The resolved path goes through File::Spec->canonpath
# so it uses the platform's separator spelling: abs_path returns forward
# slashes on Windows while the rest of the codebase spells paths with
# File::Spec, and the two spellings must not meet unnormalized.
# Input: absolute or relative path string.
# Output: canonical absolute path string when the path exists, otherwise the
# original path string.
sub _abs_existing_path {
    my ($path) = @_;
    return '' if !defined $path || $path eq '';
    return $path if !-e $path;
    my $resolved = abs_path($path);
    return File::Spec->canonpath($resolved) if $resolved;
    return $path;
}

# _shared_private_cli_root()
# Resolves the installed distribution share directory for private helper assets.
# Input: none.
# Output: absolute helper asset directory path inside the installed dist share.
sub _shared_private_cli_root {
    my @candidates = _shared_private_cli_root_candidates();
    for my $candidate (@candidates) {
        next if !defined $candidate || $candidate eq '';
        return $candidate if _private_cli_root_has_dashboard_core($candidate);
    }
    return $candidates[0];
}

# _shared_private_cli_root_candidates()
# Builds the ordered candidate list for installed private helper asset roots.
# Input: none.
# Output: list of absolute candidate directory paths.
sub _shared_private_cli_root_candidates {
    my @candidates;
    my $dist_root = eval { dist_dir('Developer-Dashboard') };
    if ( defined $dist_root && $dist_root ne '' ) {
        push @candidates, File::Spec->catdir( $dist_root, 'private-cli' );
        push @candidates, $dist_root if _looks_like_private_cli_root($dist_root);
    }

    my $module_root = _module_install_lib_root();
    if ( defined $module_root && $module_root ne '' ) {
        push @candidates, File::Spec->catdir(
            $module_root,
            'auto',
            'Developer',
            'Dashboard',
            'private-cli',
        );
        push @candidates, File::Spec->catdir(
            $module_root,
            'auto',
            'share',
            'dist',
            'Developer-Dashboard',
            'private-cli',
        );
    }

    push @candidates, _home_private_cli_root_candidates();

    my %seen;
    return grep { defined $_ && $_ ne '' && !$seen{$_}++ } @candidates;
}

# dist_dir($dist_name)
# Lazily resolves one installed distribution share root through File::ShareDir.
# Input: distribution name string.
# Output: distribution share directory path string.
sub dist_dir {
    require File::ShareDir;
    return File::ShareDir::dist_dir(@_);
}

# _module_install_lib_root()
# Resolves the installed lib/perl5 root that contains the loaded InternalCLI
# module.
# Input: none.
# Output: absolute module lib root path string.
sub _module_install_lib_root {
    my $module_path = $INC{'Developer/Dashboard/InternalCLI.pm'} || __FILE__;
    return File::Spec->rel2abs(
        File::Spec->catdir(
            dirname($module_path),
            File::Spec->updir,
            File::Spec->updir,
        )
    );
}

# _looks_like_private_cli_root($path)
# Detects whether a path already points at the private helper root instead of a
# dist share parent directory.
# Input: candidate directory path string.
# Output: boolean true when the path already looks like the private-cli root.
sub _looks_like_private_cli_root {
    my ($path) = @_;
    return 0 if !defined $path || $path eq '';
    my @parts = File::Spec->splitdir($path);
    return 0 if $parts[-1] ne 'private-cli';
    return _private_cli_root_has_dashboard_core($path);
}

# _private_cli_root_has_dashboard_core($path)
# Detects whether a candidate private-cli root contains the built-in helper
# payloads that dashboard must stage into the user runtime.
# Input: candidate directory path string.
# Output: boolean true when the candidate contains _dashboard-core.
sub _private_cli_root_has_dashboard_core {
    my ($path) = @_;
    return 0 if !defined $path || $path eq '';
    return 0 if !-d $path;
    return -f File::Spec->catfile( $path, '_dashboard-core' ) ? 1 : 0;
}

# _home_private_cli_root_candidates()
# Returns the staged home helper roots that can bootstrap checkout installs
# before the managed dd namespace has been seeded.
# Input: none.
# Output: ordered list of absolute home helper root candidate paths.
sub _home_private_cli_root_candidates {
    my $home = $ENV{HOME};
    return if !defined $home || $home eq '';
    return (
        File::Spec->catdir( $home, '.developer-dashboard', 'cli', 'dd' ),
        File::Spec->catdir( $home, '.developer-dashboard', 'cli' ),
    );
}

1;

__END__

=head1 NAME

Developer::Dashboard::InternalCLI - private runtime helper executable management

=head1 SYNOPSIS

  use Developer::Dashboard::InternalCLI;

  my $paths = Developer::Dashboard::PathRegistry->new(home => $ENV{HOME});
  Developer::Dashboard::InternalCLI::ensure_helpers(paths => $paths);

=head1 DESCRIPTION

This module manages the built-in private helper executables that Developer
Dashboard stages under F<~/.developer-dashboard/cli/dd/> instead of exposing as
global system commands.

=head1 FUNCTIONS

=head2 helper_names, helper_aliases, canonical_helper_name, helper_content, helper_path, ensure_helpers

Build and seed the built-in private helper command files. Staging is content
and bit together: a dashboard-managed helper already current by content but
stripped of its executable bit has the bit restored, off Windows, where a
shebang needs one. Only a file proven managed reaches that repair - a
user-owned target is never chmodded, and a non-file storage can stat - a fifo, a directory - is preserved,
never copied over; what the switchboard then does with it, shipped core or a
loud refusal, is C<bin/d2>'s seat. A non-empty user-owned unmarked regular file at the
staged helper or core name is preserved the same way and never restaged
over: managed is judged by the ownership marker or a recognised pre-marker
managed shape, the judgement staging itself makes, and an unmarked helper
or core never answers as the built-in - the shipped code runs through the interpreter instead, or the command dies loud naming the helper where no shipped asset stands, an unmanaged helper never its own shipped asset, home candidates counting only where managed, the non-empty operator file byte for byte as it stood. The exceptions, named: an empty unmarked file at a managed target, and a dangling or looped name, are restaged over - empty and unresolvable names carry no operator body staging preserves.

=for comment FULL-POD-DOC START

=head2 dashboard_core_path

Takes named arguments with a required C<paths> registry, and dies without one.
Returns the shared staged F<_dashboard-core> helper path under the home runtime
helper namespace root. It stages no helper and creates neither the F<cli>
directory nor the F<dd> namespace under it, but it is not a read-only lookup:
resolving the home runtime root ensures that directory, so an absent home
runtime directory is created and its permissions secured on the way through.

  my $core = Developer::Dashboard::InternalCLI::dashboard_core_path(
      paths => $paths );

=head2 ensure_dashboard_core

Takes a required C<paths> registry and stages only the shared
F<_dashboard-core> helper, creating its parent roots. Returns an array
reference holding the core helper path when it was written, or an empty array
reference when it was already current or staging was deliberately deferred.

  my $written =
      Developer::Dashboard::InternalCLI::ensure_dashboard_core(
          paths => $paths );

=head2 ensure_helper

Takes a required C<paths> registry and a helper command C<name>, and stages
that one dashboard-managed helper, plus the shared core runtime when the helper
delegates through it, without refreshing every helper on the hot command path.
An unsupported helper name dies. Returns an array reference of the helper file
paths this focused sync wrote.

  my $written = Developer::Dashboard::InternalCLI::ensure_helper(
      paths => $paths,
      name  => 'doctor',
  );

=head2 dist_dir

Takes a distribution name and returns its installed share directory, resolving
it lazily through L<File::ShareDir> so the module does not load that machinery
until a share root is actually asked for.

  my $share = Developer::Dashboard::InternalCLI::dist_dir(
      'Developer-Dashboard' );

=head1 PURPOSE

This module owns the dashboard-managed private helper assets. It decides which built-in command names exist, stages the corresponding helper files under F<~/.developer-dashboard/cli/dd/>, and names the exact staged helper paths; dispatch itself runs a canonical built-in terminal - managed, shipped through the interpreter, or loud - and only an unclaimed name layered.

=head1 WHY IT EXISTS

It exists because built-in helper staging is a product contract of its own. The switchboard must know which helpers are dashboard-managed and how to refresh them without mixing that policy into every command or shell bootstrap path.

=head1 WHEN TO USE

Use this file when adding, renaming, or removing built-in helper commands, when changing the private helper namespace, or when fixing helper staging drift between shipped assets and the home runtime copy.

=head1 HOW TO USE

Call C<ensure_helpers> with the active paths object to stage or refresh managed helpers, use C<canonical_helper_name> to normalize helper aliases, and use C<helper_path> when the switchboard needs the exact staged path it then judges, no shadow or sibling in its place.

=head1 WHAT USES IT

It is used by C<bin/d2>, by init/update flows that stage built-ins, by shell bootstrap generation, and by tests that verify helper extraction and private-helper packaging.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::InternalCLI -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/07-core-units.t t/21-refactor-coverage.t

Run the focused regression tests that most directly exercise this module's behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.


=for comment FULL-POD-DOC END

=cut
