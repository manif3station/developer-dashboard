package Developer::Dashboard::PathIdentity;

use strict;
use warnings;

our $VERSION = '6.59';

use Exporter 'import';
use Cwd qw(abs_path cwd getcwd);
use File::Spec;

our @EXPORT_OK = qw(_path_identity _same_or_descendant_path current_working_directory _resolve_symlinks _ancestor_walk_at_bound _ancestor_walk_examinable);

# current_working_directory()
# Uses native getcwd for the common physical-PWD case, verifies distinct
# absolute PWD values by device/inode to preserve logical symlinks, then falls
# back to Cwd::cwd if getcwd cannot resolve the process directory.
# Input: none; reads PWD only as an untrusted candidate.
# Output: verified logical absolute path, physical cwd, or Cwd::cwd fallback.
sub current_working_directory {
    # Cwd::getcwd (and Cwd::cwd) overwrite $ENV{PWD} with the physical
    # directory on Windows, so read the logical candidate before any
    # getcwd call: otherwise the symlink spelling is destroyed before it
    # can be verified and the identity check below can never fire.
    my $logical  = $ENV{PWD};
    my $physical = eval { getcwd() };
    if ( defined $physical && $physical ne '' ) {
        return File::Spec->canonpath($physical) if defined $logical && $logical eq $physical;

        if ( defined $logical && $logical ne '' && File::Spec->file_name_is_absolute($logical) ) {
            my @logical_stat  = stat $logical;
            my @current_stat = stat q{.};
            return File::Spec->canonpath($logical) if _same_directory_identity( \@logical_stat, \@current_stat );

            # Device/inode fields are not a reliable same-directory test on
            # every platform, so when they disagree, compare canonical
            # identities instead: two spellings of one directory resolve to
            # the same identity, while genuinely different directories do
            # not. This is what makes a logical PWD keep its symlink
            # spelling on Windows, where the stat comparison above fails.
            my $logical_id = _path_identity( $logical, empty_fallback => 1 );
            my $current_id = _path_identity( q{.},     empty_fallback => 1 );
            return File::Spec->canonpath($logical)
              if $logical_id ne '' && $logical_id eq $current_id;
        }

        return File::Spec->canonpath($physical);
    }

    my $fallback = cwd();
    return defined $fallback ? File::Spec->canonpath($fallback) : $fallback;
}

# _same_directory_identity($candidate_stat, $current_stat)
# Compares device and inode fields returned by stat, rejecting failed stats
# and the all-zero sentinel.
# Input: references to stat-result arrays, each containing device and inode.
# Output: boolean true when both arrays identify the same nonempty directory.
sub _same_directory_identity {
    my ( $candidate_stat, $current_stat ) = @_;
    return 0 if !@{$candidate_stat} || !@{$current_stat};
    return 0 if $candidate_stat->[0] == 0 && $candidate_stat->[1] == 0;
    return 0 if $candidate_stat->[0] != $current_stat->[0];
    return 0 if $candidate_stat->[1] != $current_stat->[1];
    return 1;
}

# _resolve_symlinks($path)
# Resolves every symlink component of $path, root down, following each link
# to its target (relative targets against the link's own parent directory).
# Cwd::abs_path does not resolve symlinks on Windows, so a path through a
# symlinked directory would otherwise canonicalise to a different identity
# than the same directory spelled physically - which is what makes a
# symlinked skill lib escape its root unnoticed and a symlinked home stop
# being an ancestor. On Unix abs_path already resolves links, so the walk
# is idempotent there. Returns the resolved path, or undef when a link loop
# is detected (more than forty hops through one component). With
# strict_links => 1, unreadable targets and link loops throw named errors.
# Input: path string and optional strict_links boolean.
# Output: resolved path string or undef; strict link failures throw.
sub _resolve_symlinks {
    my ( $path, %options ) = @_;
    my $strict_links = $options{strict_links} ? 1 : 0;
    return $path if !defined $path || $path eq '';
    if ( !File::Spec->file_name_is_absolute($path) ) {

        # Issue 722: a drive-relative spelling whose drive the CRT
        # cannot answer for is unanswerable, whole. rel2abs would
        # fall back to the process cwd and strip the volume, so
        # HOME=Q:leaf with no Q: silently adopted whatever leaf
        # stood under the cwd; the C walk keeps the supplied
        # spelling there, and safe parity is supplied standing in
        # both engines. Undef is this walk's standing answer for a
        # path it cannot resolve, so identity falls back to the
        # supplied spelling and containment callers refuse, never
        # a cwd tree adopted and never a tree minted for it. A
        # stale per-drive cwd the CRT answers identically to both
        # engines is not this guard: the walk misses and both fall
        # back supplied.
        if ( $^O eq 'MSWin32' && $path =~ /\A([A-Za-z]:)(?![\\\/])/ ) {
            my $drive_cwd = defined &Cwd::getdcwd ? eval { Cwd::getdcwd($1) } : undef;
            return if !defined $drive_cwd || $drive_cwd eq '';
        }
        $path = File::Spec->rel2abs($path);
    }

    my ( $volume, $directories, $file ) = File::Spec->splitpath($path);
    my @parts = grep { $_ ne '' } File::Spec->splitdir($directories);
    push @parts, $file if defined $file && $file ne '';
    my $current = $volume ne '' ? $volume . File::Spec->rootdir() : File::Spec->rootdir();

    for my $part (@parts) {
        $current = File::Spec->catdir( $current, $part );
        my ( $is_link, $target ) = _read_link_component($current);
        next if !$is_link;
        my %seen;
        my $hops = 0;
        while ($is_link) {
            die "Runtime path contains a symbolic-link loop: $current\n"
              if ++$hops > 40 && $strict_links;
            return if $hops > 40;
            die "Unable to read symbolic-link target in runtime path: $current\n"
              if ( !defined $target || $target eq '' ) && $strict_links;
            return if !defined $target || $target eq '';
            if ( File::Spec->file_name_is_absolute($target) ) {
                $current = $target;
            }
            else {
                my ( $parent_volume, $parent_dirs ) = File::Spec->splitpath($current);
                $current = File::Spec->catdir(
                    File::Spec->catpath( $parent_volume, $parent_dirs, '' ), $target );
            }
            die "Unable to resolve symbolic-link target in runtime path: $current\n"
              if $strict_links && !-e $current;
            if ( $seen{$current}++ ) {
                die "Runtime path contains a symbolic-link loop: $current\n" if $strict_links;
                return;
            }
            ( $is_link, $target ) = _read_link_component($current);
        }
    }
    return $current;
}

# _read_link_target($path)
# Reads the stored target for one link component; kept as a small named seam so
# callers can exercise a link disappearing between -l and readlink.
# Input: path string for an existing symbolic link.
# Output: target path string, or undef when the target cannot be read.
sub _read_link_target {
    return readlink $_[0];
}

# _read_link_component($path)
# Reads one recognised link component. Windows Perl tests -l against the
# junction print name, which can be empty even when the substitute target is
# valid, so read mount-point and symlink targets directly from reparse data.
# Input: one absolute path component.
# Output: recognised-link boolean and target bytes in the active Windows code
# page; unreadable recognised links return (1, undef), unsupported reparse
# tags and ordinary paths return (0, undef).
sub _read_link_component {
    my ($path) = @_;
    if ( $^O ne 'MSWin32' ) {
        return ( 0, undef ) if !-l $path;
        return ( 1, _read_link_target($path) );
    }

    require Win32API::File;
    my $attributes = Win32API::File::GetFileAttributes($path);
    my $attributes_valid = defined $attributes && $attributes != 0xFFFFFFFF;
    my $reparse_hint = $attributes_valid && ( $attributes & 0x400 );
    return ( 0, undef ) if $attributes_valid && !$reparse_hint;

    my $open_reparse = Win32API::File::fileConstant('FILE_FLAG_OPEN_REPARSE_POINT');
    my $backup_semantics = Win32API::File::fileConstant('FILE_FLAG_BACKUP_SEMANTICS');
    my $open_existing = Win32API::File::fileConstant('OPEN_EXISTING');
    my $share_read = Win32API::File::fileConstant('FILE_SHARE_READ');
    my $share_write = Win32API::File::fileConstant('FILE_SHARE_WRITE');
    my $share_delete = Win32API::File::fileConstant('FILE_SHARE_DELETE');
    die "Windows reparse constants are unavailable for runtime path: $path\n"
      if !defined $open_reparse || !defined $backup_semantics || !defined $open_existing
      || !defined $share_read || !defined $share_write || !defined $share_delete;
    my $handle = Win32API::File::CreateFile(
        $path, 0, $share_read | $share_write | $share_delete, [], $open_existing,
        $open_reparse | $backup_semantics, [] );
    return ( $reparse_hint ? ( 1, undef ) : ( 0, undef ) ) if !$handle;

    my ( $ok, $buffer, $bytes, $close_ok );
    {
        local $@;
        $ok = eval {
            $bytes = 0;
            $buffer = '';
            Win32API::File::DeviceIoControl(
                $handle, 0x000900A8, [], 0, $buffer, 16384, $bytes, [] );
        };
    }
    $close_ok = Win32API::File::CloseHandle($handle);
    die "Unable to close Windows reparse handle for runtime path: $path ($^E)\n"
      if !$close_ok;
    return ( 1, undef ) if !$ok;
    return ( 1, undef ) if !defined $bytes || $bytes < 16;
    $buffer = substr( $buffer, 0, $bytes );

    my $tag = unpack( 'V', substr( $buffer, 0, 4 ) );
    return ( 0, undef ) if $tag != 0xA0000003 && $tag != 0xA000000C;
    my $base = $tag == 0xA000000C ? 20 : 16;
    return ( 1, undef ) if $bytes < $base;
    my ( $substitute_offset, $substitute_length ) = unpack( 'v2', substr( $buffer, 8, 4 ) );
    return ( 1, undef ) if !$substitute_length || $substitute_length % 2;
    return ( 1, undef ) if $base + $substitute_offset + $substitute_length > $bytes;

    require Encode;
    my $wide_target = eval {
        Encode::decode( 'UTF-16LE', substr( $buffer, $base + $substitute_offset, $substitute_length ),
            Encode::FB_CROAK() | Encode::LEAVE_SRC() );
    };
    return ( 1, undef ) if !defined $wide_target || $@;
    if ( $wide_target =~ /\A\\\?\?\\UNC\\/i ) {
        $wide_target = '\\\\' . substr( $wide_target, 8 );
    }
    elsif ( $wide_target =~ /\A(?:\\\?\?\\|\\\\\?\\)/ ) {
        $wide_target = substr( $wide_target, 4 );
    }

    require Win32::API;
    my $get_acp = Win32::API->new( 'kernel32', 'GetACP', '', 'I' )
      or die "Unable to load GetACP for Windows runtime path identity: $path\n";
    my $code_page = $get_acp->Call();
    my $encoding = $code_page == 65001 ? 'UTF-8' : 'cp' . $code_page;
    my $target = eval {
        Encode::encode( $encoding, $wide_target, Encode::FB_CROAK() | Encode::LEAVE_SRC() );
    };
    return ( 1, undef ) if !defined $target || $@;
    return ( 1, $target );
}

# _path_identity($path, empty_fallback => 1|0)
# Normalizes a path for identity and ancestry comparisons without requiring
# the caller to care about symlink aliases such as /var versus /private/var
# on macOS.
# Input: path string, required empty_fallback boolean, and optional strict_links.
# Output: canonical existing path, a stable canonpath string, or ''; strict
# recognized-link failures throw before state-root creation can use a fallback.
sub _path_identity {
    my ( $path, %args ) = @_;
    return '' if !defined $path || $path eq '';

    my $empty_fallback = $args{empty_fallback};
    die "_path_identity requires an explicit empty_fallback => 1|0 parameter\n"
        if !defined $empty_fallback;

    # Keep an unresolved walk distinct from the current directory. On
    # Windows, abs_path(undef) can return cwd(), which would turn an
    # unanswerable drive-relative spelling into an unrelated state root.
    my $walked = $args{strict_links}
      ? _resolve_symlinks( $path, strict_links => 1 )
      : eval { _resolve_symlinks($path) };
    my $resolved = defined $walked && $walked ne ''
      ? eval { abs_path($walked) }
      : undef;
    if ($empty_fallback) {
        # abs_path returns forward slashes on Windows while File::Spec spells
        # paths with backslashes, so hand the resolved path through canonpath:
        # identities compared or returned to callers then spell the same
        # directory the same way on every platform. On Unix canonpath is a
        # no-op for the clean absolute paths abs_path returns.
        return File::Spec->canonpath($resolved) if defined $resolved && $resolved ne '';
        return File::Spec->canonpath($path);
    }
    return defined $resolved ? File::Spec->canonpath($resolved) : File::Spec->canonpath($path);
}

# _same_or_descendant_path($path, $root, empty_fallback => 1|0)
# Checks whether one path is identical to or nested beneath another path
# after canonical normalization.
# Input: candidate path string, root path string, empty_fallback => boolean
# (required, no default).
# Output: boolean; exact string matches return before filesystem resolution.
sub _same_or_descendant_path {
    my ( $path, $root, %args ) = @_;
    return 0 if !defined $path || $path eq '' || !defined $root || $root eq '';

    my $empty_fallback = $args{empty_fallback};
    die "_same_or_descendant_path requires an explicit empty_fallback => 1|0 parameter\n"
        if !defined $empty_fallback;

    return 1 if $path eq $root;

    my $path_id = _path_identity( $path, empty_fallback => $empty_fallback );
    my $root_id = _path_identity( $root, empty_fallback => $empty_fallback );
    return _same_or_descendant_identity( $path_id, $root_id );
}

# _same_or_descendant_identity($path_id, $root_id, %platform_options)
# Compares two already-normalized path identities using the same boundary rule
# as _same_or_descendant_path, allowing callers that scan several roots to
# normalize a shared candidate only once. Optional separator and case_tolerant
# values make the platform rule deterministic in tests; production defaults
# come from File::Spec for the active operating system.
# Input: canonical-or-fallback candidate and root identity strings; optional
# separator => root separator and case_tolerant => boolean.
# Output: boolean true when the identities are equal or the candidate is below
# the root at a path-component boundary.
sub _same_or_descendant_identity {
    my ( $path_id, $root_id, %platform_options ) = @_;
    return 0 if !defined $path_id || $path_id eq '' || !defined $root_id || $root_id eq '';
    my $separator = $platform_options{separator};
    $separator = File::Spec->rootdir if !defined $separator;
    die "Path identity separator must be a nonempty string\n"
      if ref($separator) || $separator eq '';
    my $case_tolerant;
    if ( exists $platform_options{case_tolerant} ) {
        $case_tolerant = $platform_options{case_tolerant};
    }
    else {
        my ($volume) = File::Spec->splitpath($root_id);
        $case_tolerant = $volume ne '' ? File::Spec->case_tolerant($volume) : 0;
    }
    my ( $candidate, $root ) = $case_tolerant ? ( lc($path_id), lc($root_id) ) : ( $path_id, $root_id );
    # Cwd::abs_path may return forward slashes on Windows while File::Spec
    # supplies a backslash root separator. Compare one separator style so
    # real descendants do not disappear from runtime-layer discovery.
    if ( $separator eq '\\' ) {
        $candidate =~ tr{\\}{/};
        $root      =~ tr{\\}{/};
        $separator = '/';
    }
    return 1 if $candidate eq $root;
    my $prefix = $root;
    $prefix .= $separator if substr( $prefix, -length($separator) ) ne $separator;
    return index( $candidate, $prefix ) == 0 ? 1 : 0;
}

# _unc_walk_state($dir)
# Classifies an ordinary Windows UNC directory for ancestor walks:
# 'bare' for the bare server, 'share' for the share root (trailing
# separator included), 'below' under a share, undef for anything else.
# Platform-gated exactly as the C ps1 root rule is: off Windows // is
# ordinary POSIX with no fictitious share bound. Extended-length and
# device spellings are deliberately not ordinary UNC
# here - issue 782 leaves them unjudged, falling through to the plain
# dirname behaviour they had before, never claimed bounded.
# Input: directory path string. Output: state string or undef.
sub _unc_walk_state {
    my ($dir) = @_;
    return if $^O ne 'MSWin32' || !defined $dir;
    my ($rest) = $dir =~ m{\A[\\/]{2}(.*)\z}s;
    return if !defined $rest || $rest =~ m{\A[?.](?:[\\/]|\z)};
    my @parts = grep { length } split m{[\\/]+}, $rest;
    return if !@parts;
    return 'bare'  if @parts == 1;
    return 'share' if @parts == 2;
    return 'below';
}

# _ancestor_walk_examinable($dir)
# Issue 782: no ancestor walk ever hands the bare UNC server to a file
# test - statting it can stall on the redirector and nothing under it
# belongs to the share. Every other directory is examinable as before.
# Input: directory path string. Output: boolean.
sub _ancestor_walk_examinable {
    my ($dir) = @_;
    my $state = _unc_walk_state($dir);
    return !( defined $state && $state eq 'bare' );
}

# _ancestor_walk_at_bound($dir)
# Issue 782: true when an ancestor walk must climb no higher - on
# Windows the ordinary UNC share root (included by the caller exactly
# once) or the bare server, so no walk reaches the bare server or the
# current drive root, the bound the C ps1 engine already keeps. The
# climb itself stays each walking package's own dirname, so POSIX,
# drive-letter, rooted and drive-relative meanings are unchanged.
# Input: directory path string. Output: boolean.
sub _ancestor_walk_at_bound {
    my ($dir) = @_;
    my $state = _unc_walk_state($dir);
    return defined $state && $state ne 'below';
}

1;

__END__

=head1 NAME

Developer::Dashboard::PathIdentity - shared canonical path identity helper

=head1 SYNOPSIS

  use Developer::Dashboard::PathIdentity qw(
      _path_identity _same_or_descendant_path current_working_directory
  );

  my $id = _path_identity( $path, empty_fallback => 1 );
  my $state_id = _path_identity( $path, empty_fallback => 1, strict_links => 1 );
  my $is_descendant = _same_or_descendant_path( $path, $root, empty_fallback => 1 );
  my $cwd = current_working_directory();

=head1 DESCRIPTION

Provides C<_path_identity> and C<_same_or_descendant_path>, the single home
for a path-normalization pair that used to be written out twice, once in
C<Developer::Dashboard::PathRegistry> (as instance methods) and once in
C<Developer::Dashboard::EnvLoader> (as class methods) (DD-903) - the same
"small helper reimplemented per file instead of shared" pattern this
project already fixed in C<Developer::Dashboard::DirEntries> (DD-762),
C<Developer::Dashboard::TextUtils> (DD-891), C<Developer::Dashboard::TimeUtils>
(DD-894), and C<Developer::Dashboard::IsoTimestamp> (DD-904).

C<_resolve_symlinks($path)> is also exported on request, internal and
unstable like the pair above. Undefined and empty input is returned as given;
a relative path is made absolute first. It then walks the components from the
root, following each symlink it meets, a relative target against the link's
own parent. On Windows it reads the substitute name of mount-point and
symbolic-link reparse records directly, so a valid target is resolved even
when the optional print name is empty. By default it returns undef where the
walk detects a loop or unreadable link. With C<strict_links =E<gt> 1>,
unreadable links, dangling targets, and loops throw named errors. A missing
runtime-layer suffix below an existing link target remains a valid supplied
spelling; only the link target itself must exist. A Windows drive-relative
spelling whose drive the CRT
cannot answer for still returns undef - never the volume stripped onto the
process current directory, so ordinary identity keeps the supplied spelling
(issue 722). Components that do not exist are kept as spelled. Its limit: a
link target is taken as a whole
and never walked component by component, so a symlinked directory inside
that target stays as spelled, and a loop reached only through such an
intermediate link is not detected - with C<a> pointing at C<b/x> and C<b>
pointing back at C<a>, the defined path through C<b/x> is returned, not
undef.

C<_path_identity($path, empty_fallback =E<gt> 1, strict_links =E<gt> 1)>
normalises the same path and throws instead of falling back when a recognised
link target cannot be read, does not exist, or forms a link loop. State-root
creation uses this mode so a failed junction target cannot produce a second
directory keyed by the junction spelling. A missing runtime-layer suffix
after an existing target remains valid. Ordinary unresolved drive-relative
paths retain their supplied-spelling behaviour.

C<_ancestor_walk_at_bound($dir)> and C<_ancestor_walk_examinable($dir)> are the
shared ancestor-walk bound (issue 782): on Windows an ordinary UNC walk
stops at the share root and the bare server is never examinable, while
POSIX, drive-letter, rooted and drive-relative paths keep plain dirname
meanings. Extended-length and device spellings are unjudged and fall
through unchanged, never claimed bounded.

=head1 FUNCTIONS

=head2 current_working_directory

  my $cwd = current_working_directory();

Takes no argument and returns the current working directory as a canonical
path string, keeping the logical PWD spelling when PWD is absolute and
provably the same directory - by device and inode, or by canonical identity
where those are not reliable - so a caller standing in a symlinked directory
is not silently moved to its physical spelling. A PWD that names somewhere
else is ignored and the physical directory returned. When getcwd itself
fails, Cwd's cwd is the fallback, undef included.

=head1 PURPOSE

Give every module that needs to compare filesystem paths for identity or
ancestry one canonical implementation to call, in either of the two edge-case
behaviors this project's two former copies actually used, rather than each
maintaining its own private copy that can silently drift.

=head1 WHY IT EXISTS

C<PathRegistry.pm>'s C<_path_identity> and C<EnvLoader.pm>'s C<_path_identity>
were nearly byte-identical, differing only in invocation style ($self vs
$class) - except for one genuine behavioral divergence: when
C<Cwd::abs_path()> returns an empty string (as opposed to C<undef>) for a
path, C<PathRegistry.pm>'s version falls back to
C<File::Spec-E<gt>canonpath($path)>, while C<EnvLoader.pm>'s version returns
the empty string as-is. Both versions already agreed on the C<undef> case
(both fall back to C<canonpath>).

Rather than silently pick one behavior and risk changing the other file's
real (if rare) semantics, this module takes an explicit
C<empty_fallback =E<gt> 1|0> parameter with no default, mirroring this
project's C<TimeUtils.pm> C<tz> and C<IsoTimestamp.pm> C<on_error>
precedent: C<empty_fallback =E<gt> 1> reproduces C<PathRegistry.pm>'s
historical behavior, C<empty_fallback =E<gt> 0> reproduces C<EnvLoader.pm>'s.

=head1 WHEN TO USE

Whenever code needs to compare two filesystem paths for identity or
ancestry across possible symlink aliases (e.g. C</var> vs C</private/var>
on macOS), rather than comparing raw path strings.

=head1 HOW TO USE

  use Developer::Dashboard::PathIdentity qw(_path_identity _same_or_descendant_path);

  my $id = _path_identity( $path, empty_fallback => 1 );
  if ( _same_or_descendant_path( $candidate, $root, empty_fallback => 1 ) ) {
      ...
  }

Both functions require C<empty_fallback> to be passed explicitly; there is
no default, so a caller cannot silently inherit the wrong edge-case
behavior for its own historical call sites.

The internal C<_same_or_descendant_identity> helper compares already-resolved
identities. It is used when one candidate must be checked against several
runtime roots, so the candidate can be canonicalized once while each root
still receives its own filesystem-aware resolution.
Component-boundary matching uses the active C<File::Spec> root separator and
case-sensitivity policy for the root's volume. This is required on Windows,
where canonical paths use backslashes and ordinary volumes are case-tolerant;
the relevant drive is queried rather than assuming C<C:>, and drive roots are
handled without adding a duplicate separator.

=head1 WHAT USES IT

C<Developer::Dashboard::PathRegistry> (via C<empty_fallback =E<gt> 1>) and
C<Developer::Dashboard::EnvLoader> (via C<empty_fallback =E<gt> 0>). The
current-directory helper is used by the switchboard and path and prompt helpers.
It calls native C<Cwd::getcwd> on each lookup. An exact C<PWD> match returns
that physical result immediately; a distinct absolute C<PWD> is accepted only
when device/inode identity matches the process directory, preserving logical
symlinks. Invalid values use the physical path, and C<Cwd::cwd> is the fallback
when C<getcwd> cannot resolve the directory.

=head1 EXAMPLES

  _path_identity( '/var/tmp', empty_fallback => 1 );
  # => '/private/var/tmp' on macOS (a real existing path resolves via abs_path)

  _same_or_descendant_path( '/home/me/project/sub', '/home/me/project', empty_fallback => 0 );
  # => 1 (true)

  current_working_directory();
  # => matching physical $ENV{PWD}, validated logical symlink path, or physical cwd

=cut
