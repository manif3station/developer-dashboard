use strict;
use warnings;
use Test::More;
use File::Spec;
use File::Temp qw(tempdir);
use IO::Select;
use Time::HiRes ();

# Issue 593: Windows spawn inherits every inheritable handle.
# A long-lived child redirected to a file must not hold its
# parent's stdout pipe: the reader gets EOF when the parent
# exits, child proven alive. Arms discriminate the holder:
# control (no child), plain engine spawn, TempSteward steward.
# Bounded reads throughout - a broken arm fails, never hangs.

my $dir = tempdir( CLEANUP => 1 );
my @inc = map { "-I$_" } grep { !ref && length } @INC;

sub write_script {
    my ( $name, $body ) = @_;
    my $file = File::Spec->catfile( $dir, $name );
    open my $fh, '>', $file or die $!;
    print $fh $body;
    close $fh;
    return $file;
}


# wait_process is WaitForSingleObject(INFINITE) on Windows and a
# blocking waitpid on POSIX, so no direct child here is waited on
# without a deadline: poll process_exited, kill on expiry, and
# collect only a child proven exited. A regression that leaves a
# fixture waiting on stdin then reds a cell instead of hanging
# the leg to its fail-safe.
sub bounded_wait {
    my ( $pid, $seconds ) = @_;
    my $deadline = Time::HiRes::time() + $seconds;
    while ( Time::HiRes::time() < $deadline ) {
        last if Developer::Dashboard::GoRoutine::process_exited($pid);
        Time::HiRes::sleep(0.1);
    }
    my $finished = Developer::Dashboard::GoRoutine::process_exited($pid) ? 1 : 0;
    if ( !$finished ) {
        kill 'KILL', $pid;
        my $kill_deadline = Time::HiRes::time() + 5;
        while ( Time::HiRes::time() < $kill_deadline
            && !Developer::Dashboard::GoRoutine::process_exited($pid) )
        {
            Time::HiRes::sleep(0.1);
        }
    }
    eval { Developer::Dashboard::GoRoutine::wait_process($pid) }
      if Developer::Dashboard::GoRoutine::process_exited($pid);
    return $finished;
}

my $sleeper = write_script( 'sleeper.pl',
    "\$| = 1;\nprint qq(child alive\\n);\nsleep 120;\n" );

my %arm_body = (
    control => '',
    spawn   => <<"PERL",
require Developer::Dashboard::GoRoutine;
my \$log = \$ARGV[1];
my \$pid = Developer::Dashboard::GoRoutine::spawn(
    [ \$^X, \$ARGV[0] ], { stdout => \$log, stderr => \$log } );
print "child=\$pid\\n";
PERL
);

for my $arm (qw(control spawn)) {
    my $parent = write_script( "parent-$arm.pl",
        "\$| = 1;\nprint qq(parent=\$\$\\n);\n"
          . $arm_body{$arm}
          . "print qq(final line\\n);\nexit 0;\n" );
    my $log = File::Spec->catfile( $dir, "$arm.log" );

    # IO::Select cannot watch pipes on Windows, so a reader
    # child slurps the parent pipe to EOF and writes what it
    # saw plus the EOF marker; this file polls bounded. The
    # reader also streams lines to a seen file as they arrive,
    # so a held pipe still names the parent and child pids.
    my $result = File::Spec->catfile( $dir, "$arm.result" );
    my $reader = write_script( "reader-$arm.pl", <<'READER' );
my ( $result, @cmd ) = @ARGV;
open my $ph, '-|', @cmd or die $!;
open my $seen, '>', "$result.seen" or die $!;
$seen->autoflush(1);
my $out = '';
while ( my $line = <$ph> ) { $out .= $line; print $seen $line; }
close $ph;
open my $fh, '>', $result or die $!;
print $fh $out, "EOF-SEEN\n";
close $fh;
READER
    require Developer::Dashboard::GoRoutine;
    Developer::Dashboard::GoRoutine::spawn(
        [ $^X, $reader, $result, $^X, @inc, $parent, $sleeper, $log ],
        { stdout => "$result.err", stderr => "$result.err" } );
    my ( $out, $eof ) = ( '', 0 );
    my $deadline = Time::HiRes::time() + 8;
    while ( Time::HiRes::time() < $deadline ) {
        if ( open my $fh, '<', $result ) {
            local $/; $out = <$fh> // ''; close $fh;
            if ( $out =~ /EOF-SEEN/ ) { $eof = 1; last; }
        }
        Time::HiRes::sleep(0.2);
    }
    if ( !$eof && open my $fh, '<', "$result.seen" ) {
        local $/; $out = <$fh> // ''; close $fh;
    }
    my ($parent_pid) = $out =~ /parent=(\d+)/;
    my ($child_pid)  = $out =~ /child=(\d+)/;
    ok( $out =~ /final line/, "$arm: parent printed its final line" )
      or diag "out: $out err: "
      . do { open my $e, '<', "$result.err"; local $/; <$e> // '' };
    ok( $eof,
        "$arm: reader gets EOF promptly after parent exit, no holder" )
      or diag "no EOF in 8s; parent=" . ( $parent_pid // q{?} ) . " alive="
      . ( $parent_pid && kill( 0, $parent_pid ) ? 1 : 0 )
      . " child=" . ( $child_pid // 'none' );
    if ( $arm eq 'spawn' ) {
        ok( $child_pid && kill( 0, $child_pid ),
            'spawn: long-lived child proven alive at EOF judgement' );
        my $logged = '';
        for ( 1 .. 50 ) {
            if ( open my $lfh, '<', $log ) { local $/; $logged = <$lfh> // ''; }
            last if $logged =~ /child alive/;
            Time::HiRes::sleep(0.1);
        }
        like( $logged, qr/child alive/,
            'spawn: redirected stdio still works, child wrote its file' );
        kill 'KILL', $child_pid if $child_pid;
    }
}

# Arms (e)(f): each Perl streaming twin by its own cell,
# (g) handle census, and the unredirected spawn. Windows only -
# the twins are Windows code and handle values are Win32; POSIX
# skips named, never passes.
SKIP: {
    skip 'streaming twins, census, unredirected and write-only console spawn are Windows-only, NOT judged here', 15
      if $^O ne 'MSWin32';

    my $run_parent = sub {
        my ( $arm, $body ) = @_;
        my $parent = write_script( "parent-$arm.pl",
            "\$| = 1;\nprint qq(parent=\$\$\\n);\n" . $body
              . "print qq(final line\\n);\nexit 0;\n" );
        my $result = File::Spec->catfile( $dir, "$arm.result" );
        my $reader = write_script( "reader-$arm.pl", <<'READER' );
my ( $result, @cmd ) = @ARGV;
open my $ph, '-|', @cmd or die $!;
open my $seen, '>', "$result.seen" or die $!;
$seen->autoflush(1);
my $out = '';
while ( my $line = <$ph> ) { $out .= $line; print $seen $line; }
close $ph;
open my $fh, '>', $result or die $!;
print $fh $out, "EOF-SEEN\n";
close $fh;
READER
        require Developer::Dashboard::GoRoutine;
        Developer::Dashboard::GoRoutine::spawn(
            [ $^X, $reader, $result, $^X, @inc, $parent, $sleeper ],
            { stdout => "$result.err", stderr => "$result.err" } );
        my ( $out, $eof ) = ( '', 0 );
        my $deadline = Time::HiRes::time() + 15;
        while ( Time::HiRes::time() < $deadline ) {
            if ( open my $fh, '<', $result ) {
                local $/; $out = <$fh> // ''; close $fh;
                if ( $out =~ /EOF-SEEN/ ) { $eof = 1; last; }
            }
            Time::HiRes::sleep(0.2);
        }
        if ( !$eof && open my $fh, '<', "$result.seen" ) {
            local $/; $out = <$fh> // ''; close $fh;
        }
        return ( $out, $eof, $result );
    };

    my %twin = (
        dispatcher => [ 'Developer::Dashboard::SkillDispatcher',
            '$obj->_spawn_streaming_child($in_r,$out_w,$err_w,[$^X,$ARGV[0]])' ],
        manager => [ 'Developer::Dashboard::SkillManager',
            '$obj->_spawn_streaming_child($in_r,$in_w,$out_r,$out_w,$err_r,$err_w,[$^X,$ARGV[0]])' ],
    );
    for my $arm (qw(dispatcher manager)) {
        my ( $mod, $call ) = @{ $twin{$arm} };
        my $body = <<"BODY";
require $mod;
my \$obj = bless {}, '$mod';
pipe(my \$out_r, my \$out_w) or die \$!;
pipe(my \$err_r, my \$err_w) or die \$!;
pipe(my \$in_r, my \$in_w) or die \$!;
\$obj->_make_stream_handle_inheritable(\$_) or die 'inheritable' for (\$in_r,\$out_w,\$err_w);
my \$pid = $call;
print "child=\$pid\\n";
BODY
        my ( $out, $eof, $result ) = $run_parent->( $arm, $body );
        my ($child) = $out =~ /child=(\d+)/;
        ok( $out =~ /final line/ && $child, "$arm streaming: child spawned, parent final line" )
          or diag "out: $out err: " . do { open my $e,'<',"$result.err"; local $/; <$e> // '' };
        ok( $eof, "$arm streaming: EOF after parent exit, twin child holds no parent pipe" );
        ok( $child && kill( 0, $child ), "$arm streaming: child alive at judgement" );
        kill 'KILL', $child if $child;
    }

    # (g) Census: inheritable file and pipe handles held on
    # purpose, values passed to an engine child; neither may
    # be the object the child finds at that value, while its
    # stdio file works. A handle VALUE alone proves nothing:
    # the child may have reused a freed value for a handle of
    # its own, so a valid handle is judged only by identity,
    # read-only - never a write through an unknown handle.
    # File identity is type, exact size and final path; pipe
    # identity is type plus the exact token peeked, unconsumed,
    # from the read end. The child first runs both identity
    # checks on handles of its own, so a checker that could
    # never say "identified" cannot pass this arm vacuously.
    {
        require Win32API::File;
        require Win32::API;
        my $base   = "census-593-$$.txt";
        my $census = File::Spec->catfile( $dir, $base );
        my $size   = 5937;
        open my $cfh, '>', $census or die $!;
        $cfh->autoflush(1);
        print $cfh 'F' x $size;
        pipe( my $pr, my $pw ) or die $!;
        my $token = "CENSUS593-$$-" . time;
        syswrite $pw, $token;
        my $set = Win32::API->new( 'kernel32', 'SetHandleInformation', 'QII', 'I' );
        my @hv = map { Win32API::File::GetOsFHandle($_) } ( $cfh, $pr );
        $set->Call( $_, 1, 1 ) for @hv;
        my $probe = write_script( 'census-child.pl', <<'CHILD' );
require Win32::API;
require Win32API::File;
my ( $file_h, $pipe_h, $base, $size, $token, $control ) = @ARGV;
my %api = (
    info  => Win32::API->new('kernel32','GetHandleInformation','NP','I'),
    type  => Win32::API->new('kernel32','GetFileType','N','I'),
    fsize => Win32::API->new('kernel32','GetFileSizeEx','NP','I'),
    path  => Win32::API->new('kernel32','GetFinalPathNameByHandleA','NPII','I'),
    peek  => Win32::API->new('kernel32','PeekNamedPipe','NPIPPP','I'),
);
sub valid { my $b = pack('L',0); $api{info}->Call( $_[0], $b ) ? 1 : 0 }
sub file_identity {
    my ( $h, $want_base, $want_size ) = @_;
    return 'absent' if !valid($h);
    my $t = $api{type}->Call($h);
    return "reused type=$t" if $t != 1;
    my $sb = pack('Q',0);
    my $sz = $api{fsize}->Call( $h, $sb ) ? unpack( 'Q', $sb ) : -1;
    my $buf = "\0" x 1024;
    my $n = $api{path}->Call( $h, $buf, 1024, 0 );
    my $path = ( $n && $n < 1024 ) ? substr( $buf, 0, $n ) : '';
    return 'identified' if $sz == $want_size && $path =~ /\Q$want_base\E$/i;
    return "reused disk size=$sz path=$path";
}
sub pipe_identity {
    my ( $h, $want ) = @_;
    return 'absent' if !valid($h);
    my $t = $api{type}->Call($h);
    return "reused type=$t" if $t != 3;
    my $buf   = "\0" x 256;
    my $got   = pack('L',0);
    my $avail = pack('L',0);
    my $left  = pack('L',0);
    return 'reused pipe peek=0'
      if !$api{peek}->Call( $h, $buf, 256, $got, $avail, $left );
    my $seen = substr( $buf, 0, unpack( 'L', $got ) );
    return 'identified' if $seen eq $want;
    return 'reused pipe bytes=' . length($seen);
}
open my $own, '>', $control or die $!;
$own->autoflush(1);
print $own 'C' x $size;
my ($cbase) = $control =~ m{([^\\/]+)$};
pipe( my $cr, my $cw ) or die $!;
# Distinct token and basename: the control handles may reuse
# the very census values, and must still not identify as them.
syswrite $cw, "$token-control";
print 'control file=',
  file_identity( Win32API::File::GetOsFHandle($own), $cbase, $size ),
  ' pipe=',
  pipe_identity( Win32API::File::GetOsFHandle($cr), "$token-control" ), "\n";
print 'census file=', file_identity( $file_h, $base, $size ), "\n";
print 'census pipe=', pipe_identity( $pipe_h, $token ), "\n";
print "stdio works\n";
CHILD
        my $log     = File::Spec->catfile( $dir, 'census.log' );
        my $control = File::Spec->catfile( $dir, "census-control-$$.txt" );
        my $pid = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, @inc, $probe, @hv, $base, $size, $token, $control ],
            { stdout => $log, stderr => $log } );
        my $finished = bounded_wait( $pid, 15 );
        ok( $finished, 'census: child finished inside its deadline' );
        my $got = do { open my $f,'<',$log; local $/; <$f> // '' };
        like( $got, qr/control file=identified pipe=identified/,
            'census: identity checks identify the child own handles' )
          or diag $got;
        like( $got, qr/stdio works/, 'census: stdio works in child' );
        ok( $got =~ /census file=(?:absent|reused)\b/
              && $got =~ /census pipe=(?:absent|reused)\b/,
            'census: neither inheritable file nor pipe is in the child, by identity' )
          or diag $got;
        close $cfh;
    }

    # Unredirected spawn: no stdin, stdout or stderr option, so
    # the engine takes all three ends from GetStdHandle, makes
    # each fit for the list (as it stands, an inheritable copy,
    # or NUL when the end is missing or will not describe
    # itself) and names them in PROC_THREAD_ATTRIBUTE_HANDLE_LIST
    # under CREATE_NO_WINDOW. Every other arm redirects at least
    # the output ends to files or pipes this spawn opened, so
    # none of them judges a parent standard handle in the list.
    # The risk named for this cell is a console-attached parent:
    # console handles are not ordinary file or pipe handles, and
    # other implementations keep them out of handle lists because
    # CreateProcess can refuse one. STAGING LIMIT, plainly: the
    # Jenkins Windows leg may have no console at all - its ends
    # are likelier a TAP pipe and NUL, and NUL is FILE_TYPE_CHAR
    # just as a console is - so a green here judges the
    # unredirected path with whatever ends this process truly
    # has, and clears the console case only if the note below
    # shows console=1 on an end. GetConsoleMode, not the file
    # type, is what tells a console from NUL. The child prints
    # nothing to any standard stream, because its stdout is this
    # test's own TAP pipe when there is one; it proves it ran by
    # a marker file alone, and never reads its stdin.
    {
        require Win32::API;
        my $std = Win32::API->new( 'kernel32', 'GetStdHandle', 'I', 'N' );
        my $type = Win32::API->new( 'kernel32', 'GetFileType', 'N', 'I' );
        my $mode = Win32::API->new( 'kernel32', 'GetConsoleMode', 'NP', 'I' );
        my $info = Win32::API->new( 'kernel32', 'GetHandleInformation', 'NP', 'I' );
        my @ends;
        for my $end ( [ stdin => -10 ], [ stdout => -11 ], [ stderr => -12 ] ) {
            my $h = $std->Call( $end->[1] );
            my $flags_buf = pack( 'L', 0 );
            my $described = ( $h && $info->Call( $h, $flags_buf ) ) ? 1 : 0;
            my $mode_buf = pack( 'L', 0 );
            push @ends,
                $end->[0]
              . ' handle=' . ( $h // 'undef' )
              . ' type=' . ( $h ? $type->Call($h) : 'none' )
              . ' console=' . ( $h && $mode->Call( $h, $mode_buf ) ? 1 : 0 )
              . ' described=' . $described
              . ' inherit='
              . ( $described && ( unpack( 'L', $flags_buf ) & 1 ) ? 1 : 0 );
        }
        note 'unredirected ends judged here (type 1 disk, 2 char'
          . ' including NUL and console, 3 pipe): ' . join( '; ', @ends );

        my $marker = File::Spec->catfile( $dir, 'unredirected.marker' );
        my $child  = write_script( 'unredirected-child.pl',
            "open my \$fh, '>', \$ARGV[0] or die \$!;\n"
              . "print \$fh qq(unredirected child ran\\n);\n"
              . "close \$fh;\n" );
        my $pid = eval {
            Developer::Dashboard::GoRoutine::spawn( [ $^X, $child, $marker ], {} );
        };
        my $spawn_error = $@ // '';
        ok( $pid && !$spawn_error,
            'unredirected: spawn with no stdio options succeeds, parent ends in the handle list' )
          or diag "spawn error: $spawn_error; ends: " . join( '; ', @ends );
        my $ran = '';
        my $deadline = Time::HiRes::time() + 15;
        while ( $pid && Time::HiRes::time() < $deadline ) {
            if ( open my $fh, '<', $marker ) {
                local $/; $ran = <$fh> // ''; close $fh;
                last if $ran =~ /unredirected child ran/;
            }
            if ( Developer::Dashboard::GoRoutine::process_exited($pid) ) {
                if ( open my $fh, '<', $marker ) {
                    local $/; $ran = <$fh> // ''; close $fh;
                }
                last;
            }
            Time::HiRes::sleep(0.1);
        }
        bounded_wait( $pid, 1 ) if $pid;
        like( $ran, qr/unredirected child ran/,
            'unredirected: child actually ran and wrote its marker' )
          or diag "marker: $ran spawn error: $spawn_error";
    }
    # Write-only console standard handle. GetConsoleMode requires
    # GENERIC_READ (Microsoft), so a CONOUT$ handle opened
    # GENERIC_WRITE alone and installed as standard output fails
    # a mode-only console test and, unfiltered, enters the handle
    # list instead of taking NUL. Normal GetStdHandle ends are
    # read-write; the exposed parent is one whose standard handle
    # was set to lesser access. Judged on the engine, the site a
    # test can stage: the menu helper has the same helper shape
    # and no seam, and the Perl twins are not reachable this way
    # (Manager pipes throughout, Dispatcher allows NUL only for
    # inherited stdin). A subprocess parent allocates a console,
    # installs the write-only end, and spawns a child that writes
    # a unique token to its stdout and a marker file; the parent
    # then reads its own screen buffer. NUL swallows the token, a
    # leaked console handle paints it, and a CreateProcess
    # refusal reds the spawn cell. No console available skips
    # named, never passes.
    {
        my $token  = "DD593-WRITEONLY-$$-" . time;
        my $marker = File::Spec->catfile( $dir, 'writeonly.marker' );
        my $report = File::Spec->catfile( $dir, 'writeonly.report' );
        my $child  = write_script( 'writeonly-child.pl',
            "\$| = 1;\nprint qq(\$ARGV[1]\\n);\n"
              . "open my \$fh, '>', \$ARGV[0] or die \$!;\n"
              . "print \$fh qq(child ran\\n); close \$fh;\n" );
        my $parent = write_script( 'writeonly-parent.pl', <<'PARENT' );
require Win32::API;
require Developer::Dashboard::GoRoutine;
use Time::HiRes ();
my ( $child, $marker, $token, $report, $log ) = @ARGV;
my %api = (
    alloc => Win32::API->new('kernel32','AllocConsole','','I'),
    open  => Win32::API->new('kernel32','CreateFileA','PIIPIIN','N'),
    mode  => Win32::API->new('kernel32','GetConsoleMode','NP','I'),
    err   => Win32::API->new('kernel32','GetLastError','','I'),
    set   => Win32::API->new('kernel32','SetStdHandle','IN','I'),
    get   => Win32::API->new('kernel32','GetStdHandle','I','N'),
    fill  => Win32::API->new('kernel32','FillConsoleOutputAttribute','NIIIP','I'),
    cursor => Win32::API->new('kernel32','SetConsoleCursorPosition','NI','I'),
    info  => Win32::API->new('kernel32','GetConsoleScreenBufferInfo','NP','I'),
    read  => Win32::API->new('kernel32','ReadConsoleOutputCharacterA','NPIIP','I'),
);
my @lines;
my $done = sub {
    open my $fh, '>', $report or die $!;
    print $fh "$_\n" for @lines;
    close $fh;
    exit 0;
};
$api{alloc}->Call();
require Config;
my $sa = ( $Config::Config{ptrsize} || 8 ) == 8
  ? pack( 'L x4 Q L x4', 24, 0, 1 ) : pack( 'L L L', 12, 0, 1 );
my $rw = $api{open}->Call( 'CONOUT$', 0xC0000000, 3, $sa, 3, 0, 0 );
my $wo = $api{open}->Call( 'CONOUT$', 0x40000000, 3, $sa, 3, 0, 0 );
if ( !$rw || !$wo || $rw == ~0 || $wo == ~0 ) {
    push @lines, 'staging=unavailable error=' . $api{err}->Call();
    $done->();
}
my $mode_buf = pack('L',0);
my $mode_ok  = $api{mode}->Call( $wo, $mode_buf ) ? 1 : 0;
my $mode_err = $api{err}->Call();
my $written  = pack('L',0);
# GENERIC_WRITE is all FillConsoleOutputAttribute asks, so this
# proves the write-only end truly is a console screen buffer.
my $fill_ok = $api{fill}->Call( $wo, 7, 1, 0, $written ) ? 1 : 0;
push @lines, "staging=ready mode_ok=$mode_ok mode_error=$mode_err fill_ok=$fill_ok";
$api{cursor}->Call( $rw, 0 );
my $old = $api{get}->Call(-11);
$api{set}->Call( -11, $wo );
my $pid = eval {
    Developer::Dashboard::GoRoutine::spawn(
        [ $^X, $child, $marker, $token ], { stderr => $log } );
};
my $spawn_error = $@ // '';
$spawn_error =~ s/\s+/ /g;
$api{set}->Call( -11, $old );
my $finished = 0;
if ($pid) {
    my $deadline = Time::HiRes::time() + 15;
    while ( Time::HiRes::time() < $deadline ) {
        last if Developer::Dashboard::GoRoutine::process_exited($pid);
        Time::HiRes::sleep(0.1);
    }
    $finished = Developer::Dashboard::GoRoutine::process_exited($pid) ? 1 : 0;
    kill 'KILL', $pid if !$finished;
}
my $ib = "\0" x 22;
my ( $cols, $rows ) = ( 120, 300 );
if ( $api{info}->Call( $rw, $ib ) ) { ( $cols, $rows ) = unpack( 's s', $ib ) }
my $cells = $cols * $rows;
$cells = 2000000 if $cells > 2000000;
my $buf = "\0" x $cells;
my $got = pack('L',0);
my $read_ok = $api{read}->Call( $rw, $buf, $cells, 0, $got ) ? 1 : 0;
push @lines,
  'spawn=' . ( $pid ? 'ok' : 'failed' ) . " finished=$finished error=$spawn_error";
push @lines,
  "buffer read_ok=$read_ok cells=" . unpack('L',$got)
  . ' token=' . ( index( $buf, $token ) >= 0 ? 'present' : 'absent' );
$done->();
PARENT
        my $log = File::Spec->catfile( $dir, 'writeonly.log' );
        my $pid = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, @inc, $parent, $child, $marker, $token, $report, $log ],
            { stdout => "$report.err", stderr => "$report.err" } );
        bounded_wait( $pid, 30 );
        my $got = do { open my $f,'<',$report; local $/; <$f> // '' };
      SKIP: {
        note "write-only console staging: $got";
        skip 'no write-only console staging on this leg (see note), NOT judged', 3
          if $got !~ /staging=ready mode_ok=0 mode_error=\d+ fill_ok=1/;
        like( $got, qr/staging=ready mode_ok=0 mode_error=\d+ fill_ok=1/,
            'write-only console: premise - console end GetConsoleMode cannot answer' )
          or diag $got;
        my $ran = do { open my $f,'<',$marker; local $/; <$f> // '' };
        ok( $got =~ /spawn=ok finished=1/ && $ran =~ /child ran/,
            'write-only console: spawn succeeds and child ran' )
          or diag "$got marker: $ran";
        like( $got, qr/buffer read_ok=1 cells=[1-9]\d* token=absent/,
            'write-only console: child stdout took NUL, token never reached the parent console' )
          or diag $got;
      }
    }

}

# HeapAlloc sets no last error: a failure must not report the
# stale 122 from sizing. Mocked Win32::API in a subprocess, so
# this judges both Perl twins on any platform.
for my $mod (qw(SkillDispatcher SkillManager)) {
    my $script = write_script( "heap-$mod.pl", <<'HEAP' );
BEGIN {
    $INC{'Win32/API.pm'} = 1;
    package Win32::API;
    sub new { bless { name => $_[2] }, $_[0] }
    sub Call {
        my ($self, @a) = @_;
        my $n = $self->{name};
        return 122 if $n eq 'GetLastError';
        if ($n eq 'GetHandleInformation') { $_[2] = pack('L',1); return 1 }
        return 1234 if $n eq 'GetProcessHeap';
        return 0 if $n eq 'HeapAlloc';
        if ($n eq 'InitializeProcThreadAttributeList') { $_[4] = pack('Q',64); return 0 }
        return 1;
    }
    package main;
}
my ($mod) = @ARGV;
require "Developer/Dashboard/$mod.pm";
my $obj = bless {}, "Developer::Dashboard::$mod";
my $ok = eval { $obj->_bounded_handle_list([100,0x80000000,0,'stdin'],[200,0x40000000,0,'stdout'],[300,0x40000000,0,'stderr']); 1 };
print $ok ? "NO-DIE\n" : "DIED: $@";
HEAP
    open my $mh, '-|', $^X, @inc, $script, $mod or die $!;
    my $out = do { local $/; <$mh> } // '';
    close $mh;
    like( $out, qr/allocating the attribute list/, "$mod: HeapAlloc failure dies naming allocation" )
      or diag $out;
    unlike( $out, qr/Windows error 122/, "$mod: HeapAlloc failure does not report stale 122" );
}

# A valid handle without HANDLE_FLAG_INHERIT is duplicated
# into an inheritable copy for the spawn only, never mutated
# in place, and the copy - not the original - is what the
# attribute list and STARTUPINFO name. No real arm stages
# this: the callers make their pipe ends inheritable first,
# so only a parent standard handle can arrive this way, and
# its flags are the harness's to choose. Scripted Win32::API
# in a subprocess, as the HeapAlloc pin, so both Perl twins
# are judged on any platform. Stdout stands inheritable as
# the control, so always-duplicate reds as surely as
# never-duplicate, and the release must close the copies it
# owns and neither parent handle.
for my $mod (qw(SkillDispatcher SkillManager)) {
    my $script = write_script( "dup-$mod.pl", <<'DUP' );
BEGIN {
    $INC{'Win32/API.pm'} = 1;
    package Win32::API;
    require Config;
    our @CALLS;
    our $LAST = 0;
    our $PTR  = ( $Config::Config{ptrsize} || 8 ) == 8 ? 'Q' : 'L';
    sub new { bless { name => $_[2] }, $_[0] }
    sub Call {
        my $n = $_[0]{name};
        return $LAST if $n eq 'GetLastError';
        if ( $n eq 'GetHandleInformation' ) {
            $_[2] = pack( 'L', $_[1] == 200 ? 1 : 0 );
            return 1;
        }
        return 777  if $n eq 'GetCurrentProcess';
        return 1234 if $n eq 'GetProcessHeap';
        return 9999 if $n eq 'HeapAlloc';
        if ( $n eq 'DuplicateHandle' ) {
            my $copy = 9000 + $_[2];
            $_[4] = pack( $PTR, $copy );
            push @CALLS,
              "dup srcproc=$_[1] orig=$_[2] dstproc=$_[3] "
              . "access=$_[5] inherit=$_[6] opts=$_[7] copy=$copy";
            return 1;
        }
        if ( $n eq 'CreateFileA' ) { push @CALLS, 'nul opened'; return 5555 }
        if ( $n eq 'InitializeProcThreadAttributeList' ) {
            return 1 if $_[1];
            $_[4] = pack( $PTR, 64 );
            $LAST = 122;
            return 0;
        }
        if ( $n eq 'UpdateProcThreadAttribute' ) {
            push @CALLS,
              "listed attr=$_[3] handles="
              . join( ',', unpack( "$PTR*", $_[4] ) )
              . " len=$_[5]";
            return 1;
        }
        if ( $n eq 'CloseHandle' ) { push @CALLS, "close $_[1]"; return 1 }
        return 1;
    }
    package main;
}
my ($mod) = @ARGV;
require "Developer/Dashboard/$mod.pm";
my $obj = bless {}, "Developer::Dashboard::$mod";
my ( $std, $attributes, $release ) = $obj->_bounded_handle_list(
    [ 100, 0x80000000, 0, 'stdin' ],
    [ 200, 0x40000000, 0, 'stdout' ],
    [ 300, 0x40000000, 0, 'stderr' ] );
print 'std=', join( ',', @{$std} ), " attributes=$attributes\n";
$release->();
print "$_\n" for @Win32::API::CALLS;
DUP
    open my $mh, '-|', $^X, @inc, $script, $mod or die $!;
    my $out = do { local $/; <$mh> } // '';
    close $mh;
    ok( $out =~ /^dup srcproc=777 orig=100 dstproc=777 access=0 inherit=1 opts=2 copy=9100$/m
          && $out =~ /^dup srcproc=777 orig=300 dstproc=777 access=0 inherit=1 opts=2 copy=9300$/m
          && $out !~ /orig=200\b/,
        "$mod: non-inheritable ends duplicated inheritable same-access, inheritable end untouched" )
      or diag $out;
    like( $out, qr/^listed attr=131074 handles=9100,200,9300 len=\d+$/m,
        "$mod: attribute list names the duplicates, never the originals" )
      or diag $out;
    like( $out, qr/^std=9100,200,9300 attributes=9999$/m,
        "$mod: STARTUPINFO handles are the duplicates" )
      or diag $out;
    my @closed = $out =~ /^close (\d+)$/gm;
    is_deeply( \@closed, [ 9100, 9300 ],
        "$mod: release closes the owned copies only, no parent handle, no NUL" )
      or diag $out;
}

# Nothing after the bounded list exists may strand it. In each
# streaming twin CreateProcessA and CloseHandle are imported
# before the list, but GetLastError is imported after it, with
# the attribute list on the heap and any duplicate or NUL handle
# owned by the release closure and no guard around the import.
# An import death there leaks all of them: the duplicates keep
# the pipe ends alive in the parent and the list is never freed.
# Scripted Win32 in a subprocess, as the pins above: stdin and
# stderr non-inheritable, so the list truly owns two duplicates,
# and the mock kills a GetLastError import only once the list
# has been built. Importing it before the list therefore passes
# as surely as releasing on the death, and CreateProcessA is
# scripted to fail so that path also ends in a death with the
# release owed; only a leak reds.
for my $mod (qw(SkillDispatcher SkillManager)) {
    my $script = write_script( "leak-$mod.pl", <<'LEAK' );
BEGIN {
    $INC{'Win32/API.pm'} = 1;
    $INC{'Win32API/File.pm'} = 1;
    package Win32API::File;
    sub GetOsFHandle { return { in => 100, out => 200, err => 300 }->{ $_[0] } }
    package Win32::API;
    require Config;
    our @CALLS;
    our $LAST  = 0;
    our $BUILT = 0;
    our $PTR   = ( $Config::Config{ptrsize} || 8 ) == 8 ? 'Q' : 'L';
    sub new {
        my ( $class, $dll, $name ) = @_;
        die "mock import death: $name\n" if $name eq 'GetLastError' && $BUILT;
        bless { name => $name }, $class;
    }
    sub Call {
        my $n = $_[0]{name};
        return $LAST if $n eq 'GetLastError';
        if ( $n eq 'GetHandleInformation' ) {
            $_[2] = pack( 'L', $_[1] == 200 ? 1 : 0 );
            return 1;
        }
        return 777  if $n eq 'GetCurrentProcess';
        return 1234 if $n eq 'GetProcessHeap';
        return 9999 if $n eq 'HeapAlloc';
        if ( $n eq 'DuplicateHandle' ) {
            $_[4] = pack( $PTR, 9000 + $_[2] );
            return 1;
        }
        if ( $n eq 'CreateFileA' ) { push @CALLS, 'nul opened'; return 5555 }
        if ( $n eq 'InitializeProcThreadAttributeList' ) {
            return 1 if $_[1];
            $_[4] = pack( $PTR, 64 );
            $LAST = 122;
            return 0;
        }
        if ( $n eq 'UpdateProcThreadAttribute' ) {
            $BUILT = 1;
            push @CALLS,
              'listed handles=' . join( ',', unpack( "$PTR*", $_[4] ) );
            return 1;
        }
        if ( $n eq 'CreateProcessA' ) {
            push @CALLS, 'create attempted';
            $LAST = 5;
            return 0;
        }
        if ( $n eq 'DeleteProcThreadAttributeList' ) {
            push @CALLS, "delete list $_[1]";
            return;
        }
        if ( $n eq 'HeapFree' )    { push @CALLS, "heapfree $_[3]"; return 1 }
        if ( $n eq 'CloseHandle' ) { push @CALLS, "close $_[1]";    return 1 }
        return 1;
    }
    package main;
}
my ($mod) = @ARGV;
require "Developer/Dashboard/$mod.pm";
my $obj = bless {}, "Developer::Dashboard::$mod";
my $ok = eval {
    $mod eq 'SkillDispatcher'
      ? $obj->_spawn_streaming_child( 'in', 'out', 'err', ['probe.exe'] )
      : $obj->_spawn_streaming_child( 'in', 'in-w', 'out-r', 'out',
        'err-r', 'err', ['probe.exe'] );
    1;
};
my $error = $@ // '';
$error =~ s/\s+/ /g;
print $ok ? "NO-DIE\n" : "DIED: $error\n";
print "$_\n" for @Win32::API::CALLS;
LEAK
    open my $mh, '-|', $^X, @inc, $script, $mod or die $!;
    my $out = do { local $/; <$mh> } // '';
    close $mh;
    like( $out, qr/^listed handles=9100,200,9300$/m,
        "$mod: list built owning two duplicates before the judged import" )
      or diag $out;
    like( $out,
        qr/^DIED: (?:mock import death: GetLastError|Cannot spawn a streaming command)/m,
        "$mod: spawn dies, by the import or the scripted CreateProcessA failure" )
      or diag $out;
    my @closed = $out =~ /^close (\d+)$/gm;
    ok( $out =~ /^delete list 9999$/m
          && $out =~ /^heapfree 9999$/m
          && "@closed" eq '9100 9300',
        "$mod: no leak - attribute list deleted and freed, owned duplicates closed" )
      or diag $out;
}

# Stdio shapes the handle list must not break.
{
    require Developer::Dashboard::GoRoutine;
    my $echo = write_script( 'echo.pl',
        "my \$in = do { local \$/; <STDIN> } // '';\n"
          . "print qq(out:\$in);\nprint STDERR qq(err line\\n);\n" );
    my $in = File::Spec->catfile( $dir, 'in.txt' );
    open my $ifh, '>', $in; print $ifh "hello"; close $ifh;
    my $same = File::Spec->catfile( $dir, 'same.log' );
    my $pid = Developer::Dashboard::GoRoutine::spawn(
        [ $^X, $echo ],
        { stdin => $in, stdout => $same, stderr => $same } );
    my $finished = bounded_wait( $pid, 15 );
    ok( $finished,
        'echo: child finished inside its deadline, not waiting on stdin' );
    my $got = do { open my $f, '<', $same; local $/; <$f> // '' };
    like( $got, qr/out:hello/, 'stdin file and stdout file work' );
    # Same path opened per stream: offsets may overwrite, so
    # the dedup judgement is the spawn succeeding with output,
    # never both lines surviving.
    like( $got, qr/err line/, 'stderr survives shared-file redirection, one handle' );
}

done_testing();

__END__

=head1 NAME

t/1188-issue593-windows-handle-inheritance.t - a long-lived child does not hold its parent pipe

=head1 PURPOSE

Pins issue 593: Windows spawn must inherit an explicit minimal
handle list, so a redirected long-lived child or steward never
keeps the parent stdout pipe open past parent exit.

=head1 WHY IT EXISTS

Builds 1089, 1093 and 1094 printed complete TAP then hung to
the fail-safe kill: prove never saw EOF. CreateProcess with
bInheritHandles TRUE and no handle list sweeps every inheritable
handle into children.

=head1 WHEN TO USE

Run when changing any Windows spawn site, the GoRoutine engine
process code, TempSteward, or stdio redirection.

=head1 HOW TO USE

Run with prove from the repository root. Bounded reads: a broken
arm fails in 15 seconds, never hangs the leg. Arms name the
holder: control, plain spawn, steward.

=head1 WHAT USES IT

The issue 593 TDD branch; 548 and 585 Windows proofs depend on
its verdict.

=head1 EXAMPLES

    prove -Iblib/lib -Iblib/arch t/1188-issue593-windows-handle-inheritance.t

=cut
