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
# exits, child proven alive, parent proven gone. Arms: control
# (no child) and plain engine spawn. The steward arm was removed
# as vacuous (it spawns through the same engine site and exits
# with its owner) and no producer arm exists - AC2 steward and
# producer stand re-ruled or owed on the ticket, never claimed
# here; AC5 composed 548/585 runs are proof slots, not this file.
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
    "\$| = 1;\nSTDERR->autoflush(1);\n"
      . "print qq(child alive\\n);\nprint STDERR qq(child stderr\\n);\nsleep 120;\n" );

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

# The defect premise itself, staged not assumed: the parent
# stdout pipe write end is made inheritable on purpose before
# any spawn, then read back, or inherit-everything could go
# green silently on a pipe Perl happened to create private.
# Build 1114 red showed this pipe inheritable as Perl made it,
# but the premise must not ride on that accident. Spliced into
# every EOF parent below; a staging that cannot set and read
# back HANDLE_FLAG_INHERIT dies naming itself, never passes.
my $inherit_note = <<'NOTE';
if ( $^O eq 'MSWin32' ) {
    require Win32::API;
    require Win32API::File;
    my $info = Win32::API->new('kernel32','GetHandleInformation','NP','I');
    my $set  = Win32::API->new('kernel32','SetHandleInformation','NII','I');
    my $h = Win32API::File::GetOsFHandle( \*STDOUT );
    my $read = sub {
        my $buf = pack('L',0);
        return $h && $info->Call( $h, $buf )
          ? ( unpack('L',$buf) & 1 ) : 'unknown';
    };
    print 'stdinherit_before=', $read->(), "\n";
    my $set_ok = $h && $set->Call( $h, 1, 1 ) ? 1 : 0;
    my $after  = $read->();
    print "stdinherit=$after\n";
    die "premise staging failed: handle=" . ( $h // 'undef' )
      . " set=$set_ok readback=$after\n"
      if !$set_ok || $after ne '1';
}
else { print "stdinherit=na\n" }
NOTE

for my $arm (qw(control spawn)) {
    my $parent = write_script( "parent-$arm.pl",
        "\$| = 1;\nprint qq(parent=\$\$\\n);\n"
          . $inherit_note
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
    ok( $parent_pid && !kill( 0, $parent_pid ),
        "$arm: parent pid proven gone at judgement" )
      or diag "out: $out";
  SKIP: {
    skip 'pipe inherit flag is Win32, NOT judged here', 1 if $^O ne 'MSWin32';
    like( $out, qr/stdinherit=1/,
        "$arm: premise - parent stdout pipe write end is inheritable" )
      or diag "out: $out";
  }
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
    skip 'streaming twins, census, unredirected, inherited, job and write-only console are Windows-only, NOT judged here', 23
      if $^O ne 'MSWin32';

    my $run_parent = sub {
        my ( $arm, $body ) = @_;
        my $parent = write_script( "parent-$arm.pl",
            "\$| = 1;\nprint qq(parent=\$\$\\n);\n" . $inherit_note . $body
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
# Child stdio read back, not assumed: distinct tokens on each
# pipe, peeked bounded so a child with no stdio reds instead
# of hanging this parent on a blocking read.
require Win32::API;
require Win32API::File;
my \$peek = Win32::API->new('kernel32','PeekNamedPipe','NPIPPP','I');
my \%seen;
my \$dl = time + 10;
while ( time < \$dl && keys \%seen < 2 ) {
    for my \$e ( [ out => \$out_r ], [ err => \$err_r ] ) {
        next if \$seen{ \$e->[0] };
        my \$buf = "\\0" x 256;
        my ( \$got, \$avail, \$left ) = ( pack('L',0) ) x 3;
        my \$h = Win32API::File::GetOsFHandle( \$e->[1] );
        if ( \$h && \$peek->Call( \$h, \$buf, 256, \$got, \$avail, \$left )
            && unpack('L',\$got) ) {
            \$seen{ \$e->[0] } = substr( \$buf, 0, unpack('L',\$got) );
        }
    }
    select undef, undef, undef, 0.1;
}
( my \$o = \$seen{out} // '' ) =~ s/\\s+/ /g;
( my \$r = \$seen{err} // '' ) =~ s/\\s+/ /g;
print "twinout=\$o\\ntwinerr=\$r\\n";
BODY
        my ( $out, $eof, $result ) = $run_parent->( $arm, $body );
        my ($child) = $out =~ /child=(\d+)/;
        ok( $out =~ /final line/ && $child, "$arm streaming: child spawned, parent final line" )
          or diag "out: $out err: " . do { open my $e,'<',"$result.err"; local $/; <$e> // '' };
        ok( $eof, "$arm streaming: EOF after parent exit, twin child holds no parent pipe" );
        ok( $child && kill( 0, $child ), "$arm streaming: child alive at judgement" );
        ok( $out =~ /twinout=child alive/ && $out =~ /twinerr=child stderr/,
            "$arm streaming: child stdio real and unswapped, tokens read off each pipe" )
          or diag "out: $out";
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
        my $wrote = print $cfh 'F' x $size;
        pipe( my $pr, my $pw ) or die $!;
        my $token = "CENSUS593-$$-" . time;
        my $sent = syswrite $pw, $token;
        my $set = Win32::API->new( 'kernel32', 'SetHandleInformation', 'QII', 'I' );
        my @hv = map { Win32API::File::GetOsFHandle($_) } ( $cfh, $pr );
        my @set_ok = map { $set->Call( $_, 1, 1 ) ? 1 : 0 } @hv;
        my $info = Win32::API->new( 'kernel32', 'GetHandleInformation', 'NP', 'I' );
        my @flags = map {
            my $b = pack( 'L', 0 );
            $info->Call( $_, $b ) ? ( unpack( 'L', $b ) & 1 ) : -1
        } @hv;
        ok( $wrote && $sent == length($token)
              && "@set_ok" eq '1 1' && "@flags" eq '1 1',
            'census: premise - full writes, both handles inheritable read back' )
          or diag "set=@set_ok flags=@flags sent=" . ( $sent // 'undef' );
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
    # Positive inherited stdio (Lena 8): the control every NUL
    # cell needs. A parent whose ends are real files, stdout
    # made non-inheritable on purpose, spawns unredirected; the
    # child must read the parent stdin file and write both
    # output files. NUL-every-end and drop-the-duplicate mutants
    # red here, where the marker-only arm above cannot see them.
    {
        my $in  = File::Spec->catfile( $dir, 'inherited.in' );
        my $out = File::Spec->catfile( $dir, 'inherited.out' );
        my $err = File::Spec->catfile( $dir, 'inherited.err' );
        open my $ifh, '>', $in or die $!;
        print $ifh "STDIN593\n";
        close $ifh;
        my $child = write_script( 'inherited-child.pl',
            "\$| = 1;\nmy \$s = do { local \$/; <STDIN> } // '';\n"
              . "\$s =~ s/\\s+/ /g;\nprint qq(INHERITED-OUT \$s\\n);\n"
              . "print STDERR qq(INHERITED-ERR\\n);\n" );
        my $parent = write_script( 'inherited-parent.pl', <<'PARENT' );
require Win32::API;
require Win32API::File;
require Developer::Dashboard::GoRoutine;
use Time::HiRes ();
my $set = Win32::API->new('kernel32','SetHandleInformation','NII','I');
my $h = Win32API::File::GetOsFHandle( \*STDOUT );
$set->Call( $h, 1, 0 ) or die 'clear inherit failed';
my $pid = Developer::Dashboard::GoRoutine::spawn( [ $^X, $ARGV[0] ], {} );
my $deadline = Time::HiRes::time() + 15;
while ( Time::HiRes::time() < $deadline
    && !Developer::Dashboard::GoRoutine::process_exited($pid) )
{
    Time::HiRes::sleep(0.1);
}
kill 'KILL', $pid if !Developer::Dashboard::GoRoutine::process_exited($pid);
PARENT
        my $pid = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, @inc, $parent, $child ],
            { stdin => $in, stdout => $out, stderr => $err } );
        ok( bounded_wait( $pid, 30 ),
            'inherited: parent and unredirected child finished inside deadline' );
        my $got_out = do { open my $f,'<',$out; local $/; <$f> // '' };
        my $got_err = do { open my $f,'<',$err; local $/; <$f> // '' };
        like( $got_out, qr/INHERITED-OUT STDIN593/,
            'inherited: non-inheritable stdout duplicated and written, stdin file read' )
          or diag "out: $got_out err: $got_err";
        like( $got_err, qr/INHERITED-ERR/,
            'inherited: stderr is the parent stderr file, not NUL, not swapped' )
          or diag "out: $got_out err: $got_err";
    }

    # Job object with the handle list (Lena 13, R4): a job child
    # redirected to a file, its own long-lived grandchild alive,
    # and termination over the job reaching the grandchild. The
    # suspended-create plus attribute-list combination ran in no
    # pin before this.
    {
        my $marker = File::Spec->catfile( $dir, 'job.marker' );
        my $log    = File::Spec->catfile( $dir, 'job.log' );
        my $child  = write_script( 'job-child.pl', <<'CHILD' );
require Developer::Dashboard::GoRoutine;
my ( $sleeper, $marker, $log ) = @ARGV;
my $g = Developer::Dashboard::GoRoutine::spawn(
    [ $^X, $sleeper ], { stdout => $log, stderr => $log } );
open my $fh, '>', $marker or die $!;
print $fh "grandchild=$g\n";
close $fh;
sleep 120;
CHILD
        my $pid = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, @inc, $child, $sleeper, $marker, "$log.g" ],
            { stdout => $log, stderr => $log, job_object => 1 } );
        my $grand;
        my $deadline = Time::HiRes::time() + 15;
        while ( Time::HiRes::time() < $deadline ) {
            my $got = do { open my $f,'<',$marker; local $/; <$f> // '' };
            ($grand) = $got =~ /grandchild=(\d+)/;
            last if $grand;
            Time::HiRes::sleep(0.1);
        }
        # Completion, not existence: on Windows kill(0) only
        # says the pid can be opened, and the job child holds a
        # spawn-registry handle to the grandchild, so an exited
        # grandchild still opens - a vacuous alive cell and a
        # termination loop that reads a dead child as alive.
        # process_exited is the unwrapped XS check: OpenProcess
        # by pid plus a zero wait, no registry entry needed, so
        # it judges a grandchild this process never spawned.
        ok( $grand && !Developer::Dashboard::GoRoutine::process_exited($grand),
            'job: grandchild alive inside the job before termination' )
          or diag 'log: ' . do { open my $f,'<',$log; local $/; <$f> // '' };
        Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' );
        my $dead = 0;
        $deadline = Time::HiRes::time() + 10;
        while ( Time::HiRes::time() < $deadline ) {
            if ( $grand && Developer::Dashboard::GoRoutine::process_exited($grand) ) { $dead = 1; last }
            Time::HiRes::sleep(0.1);
        }
        ok( $dead,
            'job: termination over the job reaches the grandchild, handle list and all' );
        kill 'KILL', $grand if $grand && !$dead;
        bounded_wait( $pid, 5 );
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
            "\$| = 1;\nmy \$p = print qq(\$ARGV[1]\\n);\n"
              . "open my \$fh, '>', \$ARGV[0] or die \$!;\n"
              . "print \$fh qq(child ran print=) . (\$p?1:0) . qq(\\n); close \$fh;\n" );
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
    write => Win32::API->new('kernel32','WriteFile','NPIPP','I'),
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
# Positive control (Lena 1): the parent paints a sentinel and
# the buffer read below must find it, or "token absent" proves
# nothing about paint at all. Cursor then moves clear of it.
my $sentinel = "DD593-SENTINEL-$$";
$api{cursor}->Call( $rw, 0 );
my $wrote = pack('L',0);
my $sent_ok = $api{write}->Call( $rw, $sentinel, length($sentinel), $wrote, 0 ) ? 1 : 0;
$api{cursor}->Call( $rw, 2 << 16 );
my $old = $api{get}->Call(-11);
my $set_ok = $api{set}->Call( -11, $wo ) ? 1 : 0;
my $set_back = ( $api{get}->Call(-11) == $wo ) ? 1 : 0;
push @lines, "sentinel_write=$sent_ok set_ok=$set_ok set_back=$set_back";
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
  . ' token=' . ( index( $buf, $token ) >= 0 ? 'present' : 'absent' )
  . ' sentinel=' . ( index( $buf, $sentinel ) >= 0 ? 'present' : 'absent' );
$done->();
PARENT
        my $log = File::Spec->catfile( $dir, 'writeonly.log' );
        my $pid = Developer::Dashboard::GoRoutine::spawn(
            [ $^X, @inc, $parent, $child, $marker, $token, $report, $log ],
            { stdout => "$report.err", stderr => "$report.err" } );
        my $parent_finished = bounded_wait( $pid, 30 );
        my $got = do { open my $f,'<',$report; local $/; <$f> // '' };
      SKIP: {
        note "write-only console staging: $got";
        # Only a console that cannot be allocated skips (Lena 2).
        # A crash, a hang or an empty report is a failure with the
        # error file named, never a quiet skip on a service leg.
        skip 'no allocatable console on this leg, write-only NOT judged', 3
          if $parent_finished && $got =~ /staging=unavailable/;
        my $ran = do { open my $f,'<',$marker; local $/; <$f> // '' };
        ok( $parent_finished
              && $got =~ /staging=ready mode_ok=0 mode_error=5 fill_ok=1/
              && $got =~ /sentinel_write=1 set_ok=1 set_back=1/,
            'write-only console: premise - denied with error 5 exactly, sentinel painted, handle installed and read back' )
          or diag "finished=$parent_finished report: $got err: "
          . do { open my $e,'<',"$report.err"; local $/; <$e> // '' };
        ok( $got =~ /spawn=ok finished=1/ && $ran =~ /child ran print=1/,
            'write-only console: spawn succeeds, child ran and its print succeeded' )
          or diag "$got marker: $ran";
        my ($cells) = $got =~ /cells=(\d+)/;
        ok( $got =~ /buffer read_ok=1/ && ( $cells // 0 ) > 1000
              && $got =~ /token=absent sentinel=present/,
            'write-only console: sentinel found in a real buffer, child token never reached it - NUL' )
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
    ok( $out =~ /Windows error 8\b/ && $out !~ /Windows error 122/,
        "$mod: HeapAlloc failure names error 8, never stale 122" ) or diag $out;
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

# Lena pin attack 18 Dec 2026: the branches the first mocks never
# reached. Every earlier mock spec had allow_nul=0, so console,
# write-only, missing and undescribable ends ran in no pin in
# either Perl twin; CreateProcessA never succeeded, so flags,
# STARTUPINFOEX, success release and the no-pid closes were
# unjudged; and no-fallback was pinned for HeapAlloc alone, so
# "on Update failure fall back to plain STARTUPINFO" was green.
# One scripted Win32 for all of it, both twins, any platform.
# The C engine and menu helper carry the same logic and remain
# Windows-leg / no-seam respectively, named, not claimed here.
my $mock_head = <<'MOCK';
BEGIN {
    $INC{'Win32/API.pm'} = 1;
    $INC{'Win32API/File.pm'} = 1;
    $INC{'Developer/Dashboard/GoRoutine.pm'} = 1;
    package Win32API::File;
    sub GetOsFHandle { return { in => 100, out => 200, err => 300 }->{ $_[0] } }
    package Developer::Dashboard::GoRoutine;
    sub _keep_spawn_handle { push @Win32::API::CALLS, "keep $_[0]" }
    package Win32::API;
    require Config;
    our @CALLS;
    our ( $LAST, $FAIL, $NUL, $PIDVAL ) = ( 0, '', 5000, 4321 );
    our ( %FLAGS, %CONSOLE, %MODE_ERR, %TYPE, %INFO_FAIL );
    our $PTR = ( $Config::Config{ptrsize} || 8 ) == 8 ? 'Q' : 'L';
    sub new { bless { name => $_[2] }, $_[0] }
    sub Call {
        my $n = $_[0]{name};
        return $LAST if $n eq 'GetLastError';
        if ( $n eq 'GetConsoleMode' ) {
            return 1 if $CONSOLE{ $_[1] };
            $LAST = $MODE_ERR{ $_[1] } // 6;
            return 0;
        }
        return $TYPE{ $_[1] } // 3 if $n eq 'GetFileType';
        if ( $n eq 'GetHandleInformation' ) {
            if ( $INFO_FAIL{ $_[1] } ) { $LAST = 6; return 0 }
            $_[2] = pack( 'L', $FLAGS{ $_[1] } // 1 );
            return 1;
        }
        return 777  if $n eq 'GetCurrentProcess';
        return 1234 if $n eq 'GetProcessHeap';
        return 9999 if $n eq 'HeapAlloc';
        if ( $n eq 'DuplicateHandle' ) {
            if ( $FAIL eq 'dup' ) { $LAST = 5; return 0 }
            $_[4] = pack( $PTR, 9000 + $_[2] );
            return 1;
        }
        if ( $n eq 'CreateFileA' ) {
            if ( $FAIL eq 'nul' ) { $LAST = 5; return 0 }
            my $h = ++$NUL;
            push @CALLS, "nul $h path=$_[1] access=$_[2]";
            return $h;
        }
        if ( $n eq 'InitializeProcThreadAttributeList' ) {
            if ( $_[1] ) {
                if ( $FAIL eq 'init' ) { $LAST = 87; return 0 }
                return 1;
            }
            $_[4] = pack( $PTR, 64 );
            $LAST = 122;
            return 0;
        }
        if ( $n eq 'UpdateProcThreadAttribute' ) {
            if ( $FAIL eq 'update' ) { $LAST = 87; return 0 }
            push @CALLS, 'listed handles='
              . join( ',', unpack( "$PTR*", $_[4] ) ) . " len=$_[5]";
            return 1;
        }
        if ( $n eq 'CreateProcessA' ) {
            my $s = $_[9];
            my ( $cb, $dw, @h );
            if ( $PTR eq 'Q' ) {
                $cb = unpack( 'L', $s );
                $dw = unpack( 'L', substr( $s, 60, 4 ) );
                @h  = unpack( 'Q Q Q Q', substr( $s, 80, 32 ) );
                $_[10] = pack( 'Q Q L L', 7001, 7002, $PIDVAL, 55 );
            }
            else {
                $cb = unpack( 'L', $s );
                $dw = unpack( 'L', substr( $s, 44, 4 ) );
                @h  = unpack( 'L L L L', substr( $s, 56, 16 ) );
                $_[10] = pack( 'L L L L', 7001, 7002, $PIDVAL, 55 );
            }
            push @CALLS,
              "create inherit=$_[5] flags=$_[6] cb=$cb dwflags=$dw "
              . 'std=' . join( ',', @h[ 0 .. 2 ] ) . " attributes=$h[3]";
            return 1;
        }
        if ( $n eq 'DeleteProcThreadAttributeList' ) {
            push @CALLS, "delete list $_[1]"; return;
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
sub spawn_it {
    return $mod eq 'SkillDispatcher'
      ? $obj->_spawn_streaming_child( 'in', 'out', 'err', ['probe.exe'] )
      : $obj->_spawn_streaming_child( 'in', 'in-w', 'out-r', 'out',
        'err-r', 'err', ['probe.exe'] );
}
sub show { print "$_\n" for @Win32::API::CALLS; @Win32::API::CALLS = () }
MOCK

sub run_mock {
    my ( $name, $mod, $body ) = @_;
    my $script = write_script( "$name-$mod.pl", $mock_head . $body );
    open my $mh, '-|', $^X, @inc, $script, $mod or die $!;
    my $out = do { local $/; <$mh> } // '';
    close $mh;
    return $out;
}

for my $mod (qw(SkillDispatcher SkillManager)) {
    my $out = run_mock( 'console', $mod, <<'BODY' );
my $R = 0x80000000; my $W = 0x40000000;
# Read-write console and write-only console (denied, char) take
# NUL in the right direction; a pipe end stays itself.
%Win32::API::CONSOLE  = ( 100 => 1 );
%Win32::API::MODE_ERR = ( 200 => 5 );
%Win32::API::TYPE     = ( 200 => 2, 300 => 3 );
my ( $std, undef, $rel ) = $obj->_bounded_handle_list(
    [100,$R,1,'stdin'], [200,$W,1,'stdout'], [300,$W,1,'stderr'] );
print 'console std=', join( ',', @{$std} ), "\n"; $rel->(); show();
# Denied pipe and invalid char (NUL itself) are NOT consoles:
# widening to any error 5 or any FILE_TYPE_CHAR reds here.
%Win32::API::CONSOLE  = ();
%Win32::API::MODE_ERR = ( 100 => 5, 200 => 6 );
%Win32::API::TYPE     = ( 100 => 3, 200 => 2 );
( $std, undef, $rel ) = $obj->_bounded_handle_list(
    [100,$R,1,'stdin'], [200,$W,1,'stdout'], [0,$W,1,'stderr'] );
print 'kept std=', join( ',', @{$std} ), "\n"; $rel->(); show();
# Undescribable parent end takes NUL; a repeated handle is
# listed once, because the list rejects a value named twice.
%Win32::API::INFO_FAIL = ( 100 => 1 );
( $std, undef, $rel ) = $obj->_bounded_handle_list(
    [100,$R,1,'stdin'], [200,$W,0,'stdout'], [200,$W,0,'stderr'] );
print 'undescribed std=', join( ',', @{$std} ), "\n"; $rel->(); show();
BODY
    ok( $out =~ /^console std=5001,5002,300$/m
          && $out =~ /^nul 5001 path=NUL access=2147483648$/m
          && $out =~ /^nul 5002 path=NUL access=1073741824$/m,
        "$mod: read-write and write-only console ends take NUL, right direction, pipe kept" )
      or diag $out;
    ok( $out =~ /^kept std=100,200,5003$/m,
        "$mod: denied pipe and invalid char are not consoles, missing end takes NUL" )
      or diag $out;
    require Config;
    my $two = 2 * ( $Config::Config{ptrsize} || 8 );
    ok( $out =~ /^undescribed std=5004,200,200$/m
          && $out =~ /^listed handles=5004,200 len=$two$/m,
        "$mod: undescribable parent end takes NUL, repeated handle listed once" )
      or diag $out;

    $out = run_mock( 'fallback', $mod, <<'BODY' );
my $R = 0x80000000; my $W = 0x40000000;
%Win32::API::FLAGS = ( 100 => 0, 200 => 1, 300 => 0 );
$Win32::API::FAIL = 'update';
my $ok = eval { spawn_it(); 1 };
my $e = $@ // ''; $e =~ s/\s+/ /g;
print $ok ? "update NO-DIE\n" : "update DIED: $e\n"; show();
for my $f (qw(init dup nul)) {
    $Win32::API::FAIL = $f;
    my @specs = $f eq 'nul'
      ? ( [0,$R,1,'stdin'], [200,$W,0,'stdout'], [300,$W,0,'stderr'] )
      : ( [100,$R,0,'stdin'], [200,$W,0,'stdout'], [300,$W,0,'stderr'] );
    $ok = eval { $obj->_bounded_handle_list(@specs); 1 };
    $e = $@ // ''; $e =~ s/\s+/ /g;
    print $ok ? "$f NO-DIE\n" : "$f DIED: $e\n"; show();
}
BODY
    ok( $out =~ /^update DIED: .*listing the standard handles.*Windows error 87/m
          && $out !~ /^create /m
          && $out =~ /^close 9100$/m && $out =~ /^close 9300$/m,
        "$mod: Update failure dies, no fallback child, owned copies released" )
      or diag $out;
    ok( $out =~ /^init DIED: .*initialising the attribute list/m
          && $out =~ /^dup DIED: .*duplicating streaming stdin/m
          && $out =~ /^nul DIED: .*opening NUL for streaming stdin/m,
        "$mod: initialise, duplicate and NUL failures all die named, no unbounded spawn" )
      or diag $out;

    $out = run_mock( 'success', $mod, <<'BODY' );
%Win32::API::FLAGS = ( 100 => 0, 200 => 1, 300 => 0 );
my $pid = spawn_it();
print "pid=$pid\n"; show();
$Win32::API::PIDVAL = 0;
my $ok = eval { spawn_it(); 1 };
my $e = $@ // ''; $e =~ s/\s+/ /g;
print $ok ? "nopid NO-DIE\n" : "nopid DIED: $e\n"; show();
BODY
    require Config;
    my $cb = ( $Config::Config{ptrsize} || 8 ) == 8 ? 112 : 72;
    like( $out,
        qr/^create inherit=1 flags=134742016 cb=$cb dwflags=256 std=9100,200,9300 attributes=9999$/m,
        "$mod: CreateProcessA inherit bit, NO_WINDOW|EXTENDED, cb, USESTDHANDLES, unswapped ends, list pointer" )
      or diag $out;
    my @closes = $out =~ /^close (\d+)$/gm;
    ok( $out =~ /^pid=4321$/m && $out =~ /^keep 4321$/m
          && ( () = $out =~ /^delete list 9999$/gm ) == 2
          && ( () = $out =~ /^heapfree 9999$/gm ) == 2
          && "@closes" eq '9100 9300 7001 7002 9100 9300 7001 7002',
        "$mod: success releases list once, keeps pid, closes copies and PROCESS_INFORMATION" )
      or diag $out;
    like( $out, qr/^nopid DIED: .*no child process id/m,
        "$mod: success with no pid dies and still closes every handle handed back" )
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
handle list, so a redirected long-lived child never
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
arm fails in 15 seconds, never hangs the leg. Arms: control,
engine spawn, both Perl twins, census, unredirected, positive
inherited, job object, write-only console, and scripted-Win32
mocks that judge the twins on any platform. Menu helper has no
seam and PowerShell Start-Process is unbounded; both are named
residuals on the ticket, not coverage here.

=head1 WHAT USES IT

The issue 593 TDD branch; 548 and 585 Windows proofs depend on
its verdict.

=head1 EXAMPLES

    prove -Iblib/lib -Iblib/arch t/1188-issue593-windows-handle-inheritance.t

=cut
