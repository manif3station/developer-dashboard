use strict;
use warnings;

# Issue 788: the indicator file signature signs ctime (stat field 10), so a
# just-closed file whose ctime refines forward with no write invalidates the
# Problem 48 stable fast path and flakes t/667 on overlay filesystems. Issue
# 761 already ruled this class: ctime is not signed, no bucket, tolerance or
# settle sleep can tell refinement from a disguised edit, and content is
# decided another way. These pins judge outcome only:
#   - a ctime-only move with identical bytes keeps the fast path, staged
#     deterministically (rename away and back, same-mode chmod), with the
#     ctime move itself asserted as a premise, never sleep-and-hope;
#   - a same-size edit with mtime restored exactly must not serve stale, so
#     merely dropping field 10 reds here by name;
#   - ordinary edit, replace, delete, creation, chmod, chown, missing and
#     malformed all still reconcile by name.
# Out of scope, named in the ticket: the PageStore and Web nav ctime seats,
# and the native watcher (disabled here, as in t/667; this is the portable
# validator). Windows ctime is creation time, so the ctime-move cells are a
# named skip there, while the disguised same-size mtime-restored rewrite runs
# on Windows too and is the deciding same-tick cell. Unrun is never a pass.
#
# Seam contract (Ryan, 20 Dec 2026): deciding content means unchanged
# validation is NOT metadata-only and never claims "without rereading".
# The honest contract is exactly: no JSON decode, no reconciliation, and
# at most one content read per file. Every physical status-file read,
# including any digest/signature read, goes through the existing observable
# seam _read_indicator_file_bytes_uncached, so the counters below see it;
# a signature that opens the file elsewhere reads zero here and reds, one
# that reads twice or decodes reds by name. Edges: an unreadable file
# reconciles by name without the signature dying, a non-regular file is
# never opened for content, missing is distinct from empty, a file that
# vanishes between stat and read differs, and a new hardlink (nlink)
# reconciles in the safe direction.

use File::Spec;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use Test::More;
use Time::HiRes ();

my $repo_root = File::Spec->catdir( $FindBin::Bin, '..' );
require lib;
lib->import( File::Spec->catdir( $repo_root, 'lib' ) );
require Developer::Dashboard::IndicatorStore;
require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::JSON;

# Every status decode seam that exists in this tree, never one assumed name
# (issue 788, Hugo caveat on PR789): before issue 785 a status file decodes
# through json_decode_stored, after it through _decode_indicator_status and
# json_decode_stored_state, while json_decode_stored stays for the inventory
# signature - so a counter on that one name alone decides nothing in the
# composed tree. All existing seams are hooked together, the hooked names are
# asserted as a premise, and a positive control proves the counter moves when
# a status decode really runs on this tree's own road
# (_read_indicator_file_uncached). A future rename or new road therefore reds
# the control loudly instead of greening a counter that cannot move.
my @STATUS_DECODE_SEAMS = grep { Developer::Dashboard::IndicatorStore->can($_) }
  qw(json_decode_stored json_decode_stored_state _decode_indicator_status);

sub _with_status_decode_counter {
    my ( $counter, $code ) = @_;
    my %original;
    no warnings 'redefine';
    no strict 'refs';
    for my $seam (@STATUS_DECODE_SEAMS) {
        my $glob = "Developer::Dashboard::IndicatorStore::$seam";
        my $orig = \&{$glob};
        $original{$seam} = $orig;
        *{$glob} = sub { ${$counter}++; return $orig->(@_); };
    }
    my $result;
    my $ok    = eval { $result = $code->(); 1 };
    my $error = $@;
    for my $seam (@STATUS_DECODE_SEAMS) {
        *{"Developer::Dashboard::IndicatorStore::$seam"} = $original{$seam};
    }
    die $error if !$ok;
    return $result;
}

my $json_encode = \&Developer::Dashboard::JSON::json_encode;
my $WINDOWS     = $^O eq 'MSWin32';
# Time::HiRes::utime is unimplemented on MSWin32 (proof 1560 died at the
# first staging call, 0 tests), so Windows stages mtime with core utime at an
# exact integer second and POSIX keeps the fractional .25. This is not a
# loosening: every restore feeds back the captured stat mtime, which on
# Windows is that same integer second by construction, and the signed-fields
# premise cells assert exact equality of what the product's HiRes stat sees
# on each platform - a restore that landed anywhere else reds the premise by
# name, never greens silently. Only atime, which no signature signs and no
# premise judges, loses its fraction to core utime. No cell is skipped for
# this, no tolerance, sleep or retry anywhere.
my $FIXED_MTIME = $WINDOWS ? 1_700_000_000 : 1_700_000_000.25;

sub _utime {
    my ( $atime, $mtime, $file ) = @_;
    return utime( int($atime), int($mtime), $file ) if $WINDOWS;
    return Time::HiRes::utime( $atime, $mtime, $file );
}

local $ENV{HOME} = tempdir( CLEANUP => 1 );
my $seq = 0;

sub _write {
    my ( $file, $bytes ) = @_;
    open my $fh, '>:raw', $file or die "write $file: $!";
    print {$fh} $bytes or die "write $file: $!";
    close $fh or die "close $file: $!";
    return;
}

sub _slurp {
    my ($file) = @_;
    open my $fh, '<:raw', $file or die "read $file: $!";
    local $/;
    my $raw = <$fh>;
    close $fh or die "close $file: $!";
    return defined $raw ? $raw : '';
}

# One fresh store, root and status file per arm, so no arm can green on
# another arm's cache. The cached signature and raw bytes are exactly what a
# stable sync would hold; the inventory matches the staged root.
sub _stage {
    my (%opts) = @_;
    $seq++;
    my $paths = Developer::Dashboard::PathRegistry->new;
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->{_indicator_sync_watcher_unavailable} = 1;
    my $root = File::Spec->catdir( $ENV{HOME}, "i788-root-$seq" );
    my $name = "i788-record-$seq";
    make_path( File::Spec->catdir( $root, $name ) );
    my $file = File::Spec->catfile( $root, $name, 'status.json' );
    my %record = ( name => $name, status => 'ok', icon => 'x' );
    $record{detail} = $opts{detail} if defined $opts{detail};
    my $raw = $json_encode->( \%record );
    if ( !$opts{missing} ) {
        _write( $file, $raw );
        _utime( $FIXED_MTIME, $FIXED_MTIME, $file )
          or die "utime $file: $!";
    }
    my $inventory = $json_encode->( [ [ $root, [$name] ] ] );
    $store->{_indicator_sync_directory_inventory_signature} = $inventory;
    $store->{_indicator_sync_directory_inventory_current}   = $inventory;
    $store->{_indicator_file_bytes_cache} = {
        $file => {
            signature => $store->_indicator_file_signature($file),
            raw       => $opts{missing} ? undef : $raw,
        }
    };
    return {
        store => $store,
        root  => $root,
        name  => $name,
        file  => $file,
        raw   => $raw,
        job   => { name => $name, indicator => { name => $name } },
        stat  => [ Time::HiRes::stat($file) ],
    };
}

sub _unchanged {
    my ($s) = @_;
    return $s->{store}
      ->_collector_sync_files_unchanged( [ $s->{root} ], [ $s->{job} ],
        skip_watcher => 1 ) ? 1 : 0;
}

# Fields a lawful signature may sign beside content: device, inode, mode,
# nlink, uid, gid, size, mtime. Atime and ctime are the moving pair.
sub _signed_fields {
    my ($stat) = @_;
    return join "\0", map { defined $_ ? $_ : '' } @{$stat}[ 0, 1, 2, 3, 4, 5, 7, 9 ];
}

# Move ctime and nothing else, or say so. The road runs until the premise is
# actually true (a coarse clock can land the first touch in the captured
# tick), bounded; this is a premise wait in the fixture, not a product
# settle sleep.
sub _move_ctime_only {
    my ( $s, $road ) = @_;
    my $before = $s->{stat}[10];
    my $deadline = Time::HiRes::time() + 5;
    while (1) {
        if ( $road eq 'rename' ) {
            my $away = $s->{file} . '.away';
            rename $s->{file}, $away or die "rename away: $!";
            rename $away, $s->{file} or die "rename back: $!";
        }
        else {
            my $mode = ( Time::HiRes::stat( $s->{file} ) )[2] & 07777;
            chmod $mode, $s->{file} or die "same-mode chmod: $!";
        }
        my @now = Time::HiRes::stat( $s->{file} );
        return \@now if $now[10] != $before;
        return undef if Time::HiRes::time() > $deadline;
        Time::HiRes::sleep(0.02);
    }
}

# --- control: untouched bytes keep the fast path, repeatedly ---------------
{
    my $s = _stage();
    is( _unchanged($s), 1, 'control: untouched status file is unchanged' );
    is( _unchanged($s), 1, 'control: and stays unchanged on revalidation' );
}

# --- requirement 1: ctime-only moves, both deterministic roads -------------
for my $road (qw(rename chmod)) {
  SKIP: {
        skip 'Windows ctime is creation time; ctime-move cells judged on POSIX', 3
          if $WINDOWS;
        my $s   = _stage();
        my $now = _move_ctime_only( $s, $road );
        skip "ctime could not be moved by $road on this filesystem", 3 if !$now;
        isnt( $now->[10], $s->{stat}[10],
            "$road premise: ctime actually moved" );
        is( _signed_fields($now) . "\0" . _slurp( $s->{file} ),
            _signed_fields( $s->{stat} ) . "\0" . $s->{raw},
            "$road premise: every signed field and the bytes are identical" );
        is( _unchanged($s), 1,
            "$road: a ctime-only move must not invalidate the fast path" );
    }
}

# --- requirement 2: the disguised edit ctime was buying ---------------------
{
    my $s = _stage();
    my $edited = $s->{raw};
    $edited =~ s/"ok"/"no"/ or die 'fixture status not found';
    die 'fixture edit changed size' if length($edited) != length( $s->{raw} );
    _write( $s->{file}, $edited );
    _utime( $s->{stat}[8], $s->{stat}[9], $s->{file} )
      or die "restore mtime: $!";
    my @now = Time::HiRes::stat( $s->{file} );
    is( _signed_fields( \@now ), _signed_fields( $s->{stat} ),
        'disguised premise: device/inode/mode/nlink/owner/size/mtime identical' );
    isnt( _slurp( $s->{file} ), $s->{raw},
        'disguised premise: the bytes really differ' );
    is( _unchanged($s), 0,
        'disguised: same-size mtime-restored edit reconciles, never stale' );
    local $s->{store}{_indicator_sync_persistent_read} = 1;
    my $item = $s->{store}->_read_indicator_file( $s->{file} );
    is( $item->{status}, 'no',
        'disguised: the persistent read serves the new bytes, not the cache' );
}

# --- content identity whole-file, order-sensitive (Iris attack) ------------
# One bounded cell, sized once and generously to the plausible truncation
# class, not to the last mutant named: an about-256K status file, a same-size
# transposition near the middle (about 128K), mtime restored exactly.
# Premises prove byte sum and the first and last 64K are all unchanged, so
# any buffer-scale cap (1K to 64K, first, last or first+last, 8192 included),
# a byte sum, or a sampled/strided signature greens the premises and reds
# the outcome by name; only whole-content identity passes. A cap above 64K
# is contrived and hostile code-read territory, named OUT here, never silent.
{
    my $detail = '0123456789abcdefghijklmnopqrstuvwxyz' x 7282;    # 262152 bytes
    my $s      = _stage( detail => $detail );
    my $start  = index( $s->{raw}, substr( $detail, 0, 36 ) );
    die 'fixture detail not found' if $start < 0;
    my $pos = $start + 131072;
    my $edited = $s->{raw};
    my ( $a, $b ) = ( substr( $edited, $pos, 1 ), substr( $edited, $pos + 1, 1 ) );
    die 'fixture transposition characters identical' if $a eq $b;
    substr( $edited, $pos, 2 ) = $b . $a;
    my $edited_detail = $detail;
    substr( $edited_detail, 131072, 2 ) = $b . $a;
    _write( $s->{file}, $edited );
    _utime( $s->{stat}[8], $s->{stat}[9], $s->{file} )
      or die "restore mtime: $!";
    my @now = Time::HiRes::stat( $s->{file} );
    ok( length( $s->{raw} ) >= 262144 && $pos > 65536
          && $pos + 2 <= length( $s->{raw} ) - 65536,
        'large premise: about 256K, transposition past first 64K and before last 64K' );
    is( _signed_fields( \@now ), _signed_fields( $s->{stat} ),
        'large premise: device/inode/mode/nlink/owner/size/mtime identical' );
    my $bytes = _slurp( $s->{file} );
    ok( $bytes ne $s->{raw}, 'large premise: the bytes really differ' );
    is( length($bytes), length( $s->{raw} ), 'large premise: size identical' );
    my $sum = sub { my $t = 0; $t += $_ for unpack 'C*', $_[0]; $t };
    ok( $sum->($bytes) == $sum->( $s->{raw} )
          && substr( $bytes, 0, 65536 ) eq substr( $s->{raw}, 0, 65536 )
          && substr( $bytes, -65536 ) eq substr( $s->{raw}, -65536 ),
        'large premise: byte sum, first 64K and last 64K all unchanged' );
    is( _unchanged($s), 0,
        'large: same-size transposition reconciles, never stale (not sum/truncated/first-last)' );
    local $s->{store}{_indicator_sync_persistent_read} = 1;
    my $item = $s->{store}->_read_indicator_file( $s->{file} );
    ok( defined $item->{detail} && $item->{detail} eq $edited_detail,
        'large: the persistent read serves the new bytes, not the cache' );
}

# --- requirement 3: every ordinary change still reconciles by name ---------
{
    my $s = _stage();
    _write( $s->{file}, $json_encode->( { name => $s->{name}, status => 'changed' } ) );
    is( _unchanged($s), 0, 'ordinary edit reconciles' );
}
{
    my $s = _stage();
    my $new = $s->{file} . '.new';
    _write( $new, $json_encode->( { name => $s->{name}, status => 'replaced' } ) );
    rename $new, $s->{file} or die "replace: $!";
    is( _unchanged($s), 0, 'replace with new bytes reconciles' );
}
SKIP: {
    skip 'Windows Perl stat inode is not a file identity here', 2 if $WINDOWS;
    my $s   = _stage();
    my $new = $s->{file} . '.new';
    _write( $new, $s->{raw} );
    _utime( $s->{stat}[8], $s->{stat}[9], $new ) or die "utime: $!";
    rename $new, $s->{file} or die "replace identical: $!";
    my @now = Time::HiRes::stat( $s->{file} );
    isnt( $now[1], $s->{stat}[1],
        'identical-replace premise: the inode really changed' );
    is( _unchanged($s), 0,
        'identical-bytes replace still reconciles: identity is signed' );
}
{
    my $s = _stage();
    unlink $s->{file} or die "unlink: $!";
    is( _unchanged($s), 0, 'delete reconciles' );
}
{
    my $s = _stage( missing => 1 );
    _write( $s->{file}, $s->{raw} );
    is( _unchanged($s), 0, 'a cached-missing file appearing reconciles' );
}
{
    my $s = _stage();
    _write( $s->{file}, '{not json' );
    is( _unchanged($s), 0, 'malformed bytes reconcile, never a stable hit' );
}
{
    my $s = _stage();
    _write( $s->{file}, '' );
    is( _unchanged($s), 0, 'truncation to empty reconciles' );
}
SKIP: {
    skip 'chmod mode bits are POSIX here', 2 if $WINDOWS;
    my $s    = _stage();
    my $mode = $s->{stat}[2] & 07777;
    chmod( $mode ^ 0100, $s->{file} ) or die "chmod: $!";
    my @now = Time::HiRes::stat( $s->{file} );
    isnt( $now[2], $s->{stat}[2], 'chmod premise: the mode really changed' );
    is( _unchanged($s), 0, 'a real chmod reconciles' );
}
SKIP: {
    skip 'chown is POSIX here', 2 if $WINDOWS;
    my $s = _stage();
    my $other_uid = $s->{stat}[4] == 65534 ? 0 : 65534;
    my $done = chown $other_uid, -1, $s->{file};
    skip 'this leg may not chown to another owner', 2 if !$done;
    my @now = Time::HiRes::stat( $s->{file} );
    isnt( $now[4], $s->{stat}[4], 'chown premise: the owner really changed' );
    is( _unchanged($s), 0, 'a real chown reconciles' );
}

# --- the user outcome: a stable sync survives ctime-only moves -------------
SKIP: {
    skip 'Windows ctime is creation time; sync ctime cell judged on POSIX', 3
      if $WINDOWS;
    my $paths = Developer::Dashboard::PathRegistry->new;
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->{_indicator_sync_watcher_unavailable} = 1;
    my @jobs = map {
        {   name      => "i788-sync-$_",
            cwd       => 'home',
            code      => 'return 0;',
            indicator => { name => "i788-sync-$_", icon => 'x', priority => $_ },
        }
    } 1 .. 3;
    my %opts = (
        return_indicators            => 1,
        return_unchanged             => 1,
        skip_indicators_if_unchanged => 1,
    );
    $store->sync_collectors( \@jobs, %opts );
    $store->sync_collectors( \@jobs, %opts );
    my @files = grep { -f $_ } keys %{ $store->{_indicator_file_bytes_cache} || {} };
    ok( scalar(@files) >= 3, 'sync premise: the stable cache holds the status files' );
    my $moved = 0;
    for my $file (@files) {
        my $s = { file => $file, stat => [ Time::HiRes::stat($file) ] };
        $moved++ if _move_ctime_only( $s, 'rename' );
    }
    skip 'ctime could not be moved on this filesystem', 2 if !$moved;
    ok( $moved >= 1, 'sync premise: at least one status ctime actually moved' );
    my $result = $store->sync_collectors( \@jobs, %opts );
    is( $result->{unchanged} ? 1 : 0, 1,
        'sync: ctime-only moves keep the Problem 48 fast path' );
}


# --- seam contract: no decode, no reconciliation, one read per file -------
{
    my $s = _stage();
    my $orig_bytes = \&Developer::Dashboard::IndicatorStore::_read_indicator_file_bytes_uncached;
    my $orig_plan  = \&Developer::Dashboard::IndicatorStore::_collector_sync_plan;
    ok( scalar @STATUS_DECODE_SEAMS,
        "seam premise: status decode seams hooked are @STATUS_DECODE_SEAMS" );
    my $control_decodes = 0;
    my $control_item    = _with_status_decode_counter(
        \$control_decodes,
        sub { $s->{store}->_read_indicator_file_uncached( $s->{file} ) } );
    ok( $control_decodes > 0
          && ref($control_item) eq 'HASH'
          && $control_item->{name} eq $s->{name},
        'seam positive control: a real status decode on this tree moves the decode counter' );
    my $control_plans = 0;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::IndicatorStore::_collector_sync_plan = sub {
            $control_plans++;
            return $orig_plan->(@_);
        };
        $s->{store}->_collector_sync_plan( $s->{job},
            indicator_roots => [ $s->{root} ] );
    }
    ok( $control_plans > 0,
        'seam positive control: a real reconciliation plan moves the plan counter' );
    my %reads;
    my ( $decodes, $plans ) = ( 0, 0 );
    my $result;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::IndicatorStore::_read_indicator_file_bytes_uncached = sub {
            $reads{ $_[1] }++;
            return $orig_bytes->(@_);
        };
        local *Developer::Dashboard::IndicatorStore::_collector_sync_plan = sub {
            $plans++;
            return $orig_plan->(@_);
        };
        $result = _with_status_decode_counter( \$decodes, sub { _unchanged($s) } );
    }
    is( $result, 1, 'seam: unchanged validation still hits the fast path' );
    is( $reads{ $s->{file} } || 0, 1,
        'seam: exactly one physical content read per file, through the observable seam' );
    is( $decodes, 0, 'seam: unchanged validation decodes no JSON' );
    is( $plans, 0, 'seam: unchanged validation runs no reconciliation plan' );
}

# --- edges ------------------------------------------------------------------
SKIP: {
    skip 'chmod 000 is POSIX here', 2 if $WINDOWS;
    my $s = _stage();
    chmod 0000, $s->{file} or die "chmod 000: $!";
    my $readable = open my $probe, '<:raw', $s->{file};
    close $probe if $readable;
    if ($readable) {
        chmod 0644, $s->{file};
        skip 'this leg reads chmod 000 anyway (root); unreadable arm judged on a normal leg', 2;
    }
    my $result = eval { _unchanged($s) };
    my $died = $@;
    chmod 0644, $s->{file};
    is( $died ? 1 : 0, 0, 'unreadable: the signature does not die or crash the validator' );
    is( $result, 0, 'unreadable: chmod 000 reconciles by name' );
}
SKIP: {
    skip 'FIFO is POSIX here', 2 if $WINDOWS;
    my $s = _stage();
    unlink $s->{file} or die "unlink: $!";
    require POSIX;
    POSIX::mkfifo( $s->{file}, 0644 ) or skip 'this leg may not mkfifo', 2;
    my ( $result, $timed_out );
    {
        local $SIG{ALRM} = sub { $timed_out = 1; die "i788 alarm\n" };
        alarm 5;
        $result = eval { _unchanged($s) };
        alarm 0;
    }
    is( $timed_out ? 1 : 0, 0, 'non-regular: a FIFO is never opened for content, no hang' );
    is( $result, 0, 'non-regular: a FIFO in place of the status file reconciles' );
}
{
    my $s = _stage();
    unlink $s->{file} or die "unlink: $!";
    make_path( $s->{file} );
    my $result = eval { _unchanged($s) };
    is( $@ ? 1 : 0, 0, 'non-regular: a directory does not crash the validator' );
    is( $result, 0, 'non-regular: a directory in place of the status file reconciles' );
}
{
    my $s = _stage( missing => 1 );
    my $missing_sig = $s->{store}->_indicator_file_signature( $s->{file} );
    _write( $s->{file}, '' );
    isnt( $s->{store}->_indicator_file_signature( $s->{file} ), $missing_sig,
        'missing is distinct from empty in the signature' );
    is( _unchanged($s), 0, 'a cached-missing file appearing empty reconciles' );
    $s->{store}{_indicator_file_bytes_cache}{ $s->{file} } = {
        signature => $s->{store}->_indicator_file_signature( $s->{file} ),
        raw       => '',
    };
    is( _unchanged($s), 1, 'a cached empty file is unchanged, not missing' );
    unlink $s->{file} or die "unlink: $!";
    is( _unchanged($s), 0, 'a cached empty file vanishing reconciles' );
}
{
    # Race: stat sees the regular file, the content read finds it gone.
    # Staged at the observable seam, the only deterministic road.
    my $s = _stage();
    my $result;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::IndicatorStore::_read_indicator_file_bytes_uncached = sub {
            unlink $_[1];
            return undef;
        };
        $result = eval { _unchanged($s) };
    }
    is( $@ ? 1 : 0, 0, 'race: vanishing between stat and read does not crash the validator' );
    is( $result, 0, 'race: vanishing between stat and read differs, never a stable hit' );
}
SKIP: {
    skip 'hardlink nlink is POSIX here', 2 if $WINDOWS;
    my $s = _stage();
    my $linked = link $s->{file}, $s->{file} . '.hardlink';
    skip 'this filesystem may not hardlink', 2 if !$linked;
    my @now = Time::HiRes::stat( $s->{file} );
    isnt( $now[3], $s->{stat}[3], 'nlink premise: the link count really changed' );
    is( _unchanged($s), 0, 'nlink: a new hardlink reconciles, safe direction named' );
}

# --- fast-path measurement, evidenced not assumed --------------------------
# No timing threshold is asserted: a wall-clock bound would flake on a loaded
# leg and prove nothing. The cell proves the many-file validation still hits
# the fast path every time, and the diagnostic carries the measured cost so
# the proof log shows what deciding content costs on that leg.
{
    my $paths = Developer::Dashboard::PathRegistry->new;
    my $store = Developer::Dashboard::IndicatorStore->new( paths => $paths );
    $store->{_indicator_sync_watcher_unavailable} = 1;
    my $root = File::Spec->catdir( $ENV{HOME}, 'i788-measure-root' );
    my ( @names, %cache, @jobs );
    for my $i ( 1 .. 24 ) {
        my $name = sprintf 'i788-measure-%02d', $i;
        push @names, $name;
        make_path( File::Spec->catdir( $root, $name ) );
        my $file = File::Spec->catfile( $root, $name, 'status.json' );
        my $raw = $json_encode->(
            { name => $name, status => 'ok', icon => 'x', detail => 'd' x 400 } );
        _write( $file, $raw );
        _utime( $FIXED_MTIME, $FIXED_MTIME, $file ) or die "utime: $!";
        $cache{$file} = { signature => $store->_indicator_file_signature($file), raw => $raw };
        push @jobs, { name => $name, indicator => { name => $name } };
    }
    my $inventory = $json_encode->( [ [ $root, [ sort @names ] ] ] );
    $store->{_indicator_sync_directory_inventory_signature} = $inventory;
    $store->{_indicator_sync_directory_inventory_current}   = $inventory;
    $store->{_indicator_file_bytes_cache}                    = \%cache;
    my $iterations = 20;
    my $started    = Time::HiRes::time();
    my $hits       = 0;
    $hits += $store->_collector_sync_files_unchanged( [$root], \@jobs, skip_watcher => 1 )
      ? 1 : 0
      for 1 .. $iterations;
    my $elapsed = Time::HiRes::time() - $started;
    diag sprintf 'issue 788 measurement: %d validations of 24 status files in %.1f ms (%.2f ms per validation)',
      $iterations, $elapsed * 1000, $elapsed * 1000 / $iterations;
    is( $hits, $iterations, 'measurement: every many-file validation hits the fast path' );
}

done_testing();

__END__

=pod

=head1 NAME

1285-issue788-indicator-ctime.t - indicator signature ignores ctime-only moves

=head1 PURPOSE

Verifies that the indicator status-file signature used by the Problem 48
stable fast path does not sign ctime, so a file whose ctime moves with no
write keeps the fast path, while content is still decided whole: a same-size
edit with mtime restored exactly, including a transposition in the middle of
an about-256K file, reconciles and never serves stale bytes. It also pins the
honest seam contract - unchanged validation decodes no JSON, runs no
reconciliation, and reads each file at most once through the observable read
seam - and the unreadable, non-regular, missing, race and hardlink edges.

=head1 WHY IT EXISTS

A just-closed file on an overlay filesystem can have its ctime refined
forward with no write at all, which invalidated the stable fast path and
flaked the collector-sync roots test. Issue 761 already ruled this class:
ctime is not signed, and no bucket, tolerance or settle sleep can tell
refinement from a disguised edit, so content must be decided another way.
This test holds both halves at once, so merely dropping the ctime field, or
signing a byte sum or a truncated prefix, reds by name.

=head1 WHEN TO USE

Run this test after changing the indicator file signature, the stable
fast-path validator, the persistent status-file read, or the read seam they
share in C<Developer::Dashboard::IndicatorStore>.

=head1 HOW TO USE

Run it directly from the repository root with the test harness; it stages its
own temporary homes, roots and status files, disables the native watcher as
the collector-sync roots test does, and needs no network, server or running
dashboard. The ctime-move cells are a named skip on Windows, where ctime is
creation time, while the disguised same-size mtime-restored rewrite runs
there too. Read a failure by its cell name: premises are asserted before
outcomes, so a red premise means the fixture could not stage the claimed
state on that leg, and a red outcome means the signature contract moved.

  prove -lv t/1285-issue788-indicator-ctime.t

=head1 WHAT USES IT

The repository test suite runs this contract test. Production collector
synchronization uses the same signature and validator on every dashboard
request that declares collector-backed indicators.

=head1 EXAMPLES

  prove -lv t/1285-issue788-indicator-ctime.t
  prove -lv t/667-problem48-collector-sync-roots.t t/1285-issue788-indicator-ctime.t

=cut
