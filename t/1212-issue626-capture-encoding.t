# Issue 626 pins, middle shape (Ryan, 19 Dec 2026): real handles
# kept, Wide character warning discipline for product-run code,
# flag-aware streamed encoding, valid UTF-8 source decoded.
# Named here so silence is never a claim, dispositioned by
# Ryan 19 Dec 2026 on issue 626 comment 7866091661 (ground 1
# closed): probe612, openscalar612, openenc612, printfmix612
# and the binmode table explicitly ruled out in writing: openscalar, openenc UTF-16LE and
# probe eof (unprobed on real handles either way), printfmix
# (sprintf upgrades raw bytes before any handle), the binmode table,
# semicolon and reserved parameter names (657), the narrow UTF-8
# layer (ruled out: it double-encodes raw bytes and kills
# syswrite), and a full tied handle. t/1191 TODOs dispositioned here; its
# green descriptor set is the regression contract, run not copied;
# its seven 626 capture TODO cells are un-TODOed in this branch
# and the four ruled-out cells reworded citing comment
# 7866091661, binmode green cells 612 regression only. No
# TODO-pass accepted silently. No coverage percentage gate
# (Michael, 18 Dec 2026). No 6.59 place claimed.
# Binary contract, narrower reading: an invalid byte must never
# lose the valid text beside it or raise a runtime error; whether
# capture spells it FFFD or Latin-1 is not pinned here, because
# cafe-alone exact may honestly require the Latin-1 reading.
# Streamed Ajax is a wire: raw bytes whole. Path rule pinned is
# no Wide line and no module line in these pages; 656 owns error
# bodies generally.

use strict;
use warnings;

use Config ();
use Encode qw(decode encode FB_CROAK);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More tests => 70;
use URI::Escape qw(uri_escape uri_escape_utf8);

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Auth;
use Developer::Dashboard::Codec;
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;

$ENV{PERL5LIB} = join( $Config::Config{path_sep}, "$Bin/../lib", "$Bin/../blib/lib", "$Bin/../blib/arch",
    grep { length } ( $ENV{PERL5LIB} // '' ) );
my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS};
delete local $ENV{DEVELOPER_DASHBOARD_SSL_PROXIED};
delete local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
delete local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};
chdir $home or die "chdir $home: $!";

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $files    = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $store    = Developer::Dashboard::PageStore->new( paths => $paths );
my $config   = Developer::Dashboard::Config->new( files => $files, paths => $paths );
my $auth     = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $app      = Developer::Dashboard::Web::App->new(
    auth => $auth, config => $config, pages => $store, sessions => $sessions );

my $sep  = ':' . ( '-' x 80 ) . ':';
my $zh   = "\x{4e2d}\x{6587}";
my $cafe = "caf\x{e9}";
my $emo  = "\x{1F600}";
my $root = dirname( $store->page_file('root626') );
make_path("$root/ajax");

sub _drain {
    my ($body) = @_;
    return $body if ref($body) ne 'HASH' || ref( $body->{stream} ) ne 'CODE';
    my $out = '';
    $body->{stream}->( sub { $out .= $_[0] if defined $_[0] } );
    return $out;
}

my $request = sub {
    my (%args) = @_;
    my $response = eval {
        my $r = $app->handle( remote_addr => '127.0.0.1',
            headers => { host => '127.0.0.1' }, %args );
        [ $r->[0], $r->[1], _drain( $r->[2] ), $r->[3] || {} ];
    };
    return ( $response, $@ );
};
my $as_text = sub {
    my ($s) = @_;
    $s //= '';
    return $s if utf8::is_utf8($s);
    return eval { decode( 'UTF-8', $s, FB_CROAK ) } // $s;
};
my $leaks = sub { $_[0] =~ /\.pm\s+line\s+\d+/ || $_[0] =~ /\Q$home\E/ };
my $count = sub { my ( $h, $n ) = @_; my $c = 0; $c++ while $h =~ /\Q$n\E/g; $c };
# Exact once, and the same marker in mojibake spelling absent.
# Marker-scoped, so editor-source echo (625) cannot couple in.
my $once = sub {
    my ( $hay, $want ) = @_;
    return 0 unless $count->( $hay, $want ) == 1;
    for my $pair ( [ $zh, "\xe4\xb8\xad\xe6\x96\x87" ], [ $cafe, "caf\xc3\xa9" ] ) {
        next unless index( $want, $pair->[0] ) >= 0;
        ( my $bad = $want ) =~ s/\Q$pair->[0]\E/$pair->[1]/g;
        return 0 if index( $hay, $bad ) >= 0;
    }
    return 1;
};
my $disk_bytes = sub {
    open my $fh, '<', $_[0] or return '';
    binmode $fh; local $/; return <$fh> // '';
};
# Issue 651, merged on master a93b6612b0f8 (PR 679) after these
# pins were written: a saved page named in the blank editor and
# Played direct no longer renders at the root. The contract, read
# from the merged code and its t/1191 cells, not invented here:
# the root road saves whole, then answers 303 exact (the landing
# a GET whatever posted, never a 307 or 308 re-posting the
# instruction) to the stored id under /app/ with the render
# marker, ?dd_render=1, and the redirect stands before any
# preparation, so CODE runs once on the GET that lands, never on
# the POST and never twice. Every id here is flat ASCII, so the
# exact Location is a literal, no encoding formula copied from
# the product. So every CODE cell below judges the whole road,
# not just the page at the end of it: 303 and the exact Location,
# a counter in CODE0 proving zero runs on the POST and exactly
# one on the landing GET, then the encoding demand unchanged on
# the page the GET serves. The counter rides the CODE0 line
# itself, so no line number moves under the warning-discipline
# cells, and it names its file through $ENV{HOME}, so no home
# path is spelled in a page whose leak demand must stay honest.
# A POST that is not that 303 to that Location is handed back
# unfollowed and the cell stands red on it; no other redirect is
# ever followed, and the GET is issued to the Location actually
# served, not to an address composed here.
my $code_page = sub {
    my ( $id, @blocks ) = @_;
    my $count_file = File::Spec->catfile( $home, "dd626-count-$id" );
    unlink $count_file;
    my $runs = sub {
        my $bytes = $disk_bytes->($count_file);
        my $n = 0;
        $n++ while $bytes =~ /\n/g;
        return $n;
    };
    my $counter = q~{ open my $cf626, '>>', $ENV{HOME} . '/dd626-count-~ . $id
      . q~' or die "count626: $!"; print {$cf626} "1\n"; close $cf626 or die "count626: $!"; } ~;
    $blocks[0] =~ s/\A(CODE\d+: )/$1$counter/
      or die "626 fixture: first block for $id is no CODE block";
    my $instruction = "TITLE: T626\n$sep\nBOOKMARK: $id\n$sep\n"
      . join( "$sep\n", map { "$_\n" } @blocks )
      . "$sep\nHTML: <p>$id-mk</p>\n";
    my ( $posted, $error ) = $request->(
        path => '/', method => 'POST',
        body => 'mode=render&instruction=' . uri_escape_utf8($instruction) );
    my $post_runs = $runs->();
    my $want_location = "/app/$id?dd_render=1";
    my $location = $posted ? ( $posted->[3]{Location} // '' ) : '';
    my $landing = 'POST ' . ( $posted ? $posted->[0] : 'none' )
      . " Location $location want $want_location; CODE runs on POST $post_runs";
    return ( $posted, $posted ? $as_text->( $posted->[2] ) : '', $error, 0, $landing )
      if !$posted || $posted->[0] != 303 || $location ne $want_location;
    my ( $path, $query ) = split /\?/, $location, 2;
    my ( $response, $get_error ) = $request->(
        path => $path, ( defined $query ? ( query => $query ) : () ) );
    my $get_runs = $runs->();
    $landing .= "; CODE runs after landing GET $get_runs";
    return ( $response, $response ? $as_text->( $response->[2] ) : '', $get_error,
        ( $post_runs == 0 && $get_runs == 1 ) ? 1 : 0, $landing );
};
# Wire bytes through a real syswrite to a file, as t/1191: a wide
# chunk dies here as it dies on a socket, named as such.
my $wire = sub {
    my (%args) = @_;
    my $r = eval { $app->handle( remote_addr => '127.0.0.1',
        headers => { host => '127.0.0.1' }, %args ) };
    return ( undef, '', $@, '', { streamed => 0, chunks => 0 } ) if !$r;
    my @chunks; my $stream_err = ''; my $streamed = 0; my $committed; my $begin_calls = 0;
    if ( ref( $r->[2] ) eq 'HASH' && ref( $r->[2]{stream} ) eq 'CODE' ) {
        $streamed = 1;
        # Committed status through begin (656): the deferred
        # tuple 200 is not the answer a client gets.
        # DancerApp model exactly: begin first-wins (later calls
        # ignored, but counted), empty chunk commits nothing,
        # first non-empty chunk auto-begins at deferred status.
        # Client status is first of {begin, first non-empty chunk}.
        my $begin = sub { $begin_calls++;
            $committed = ( defined $_[0] && $_[0] ne '' ? $_[0] : $r->[0] )
              if !defined $committed; 1 };
        eval { $r->[2]{stream}->( sub { my ($c)=@_;
                    return 1 if !defined $c || $c eq '';
                    $begin->( $r->[0] ); push @chunks, $c; 1 },
                $begin ) };
        $stream_err = $@;
    } else { @chunks = ( $r->[2] // '' ) }
    my $file = File::Spec->catfile( $home, 'wire626.bin' );
    open my $wfh, '>', $file or die "wire: $!";
    binmode $wfh;
    my $written = eval { syswrite( $wfh, $_ ) for @chunks; 1 };
    my $write_err = $@; close $wfh;
    # Premise for every streamed cell (Maya, 19 Dec 2026): the
    # stream route was actually taken and emitted. Observed chunk
    # boundaries are deliberately not pinned: a correct fix may
    # buffer a partial sequence and emit it whole.
    return ( defined $committed ? $committed : $r->[0],
        $written ? $disk_bytes->($file) : '', $write_err || $stream_err,
        $r->[1] // '', { streamed => $streamed, chunks => scalar @chunks,
            committed => $committed, begin_calls => $begin_calls, deferred => $r->[0] } );
};
my $saved = sub {
    my ( $name, $code, $query ) = @_;
    open my $fh, '>', "$root/ajax/$name" or die "seed $name: $!";
    binmode $fh;
    print {$fh} utf8::is_utf8($code) ? encode( 'UTF-8', $code ) : $code;
    close $fh;
    return $wire->( path => "/ajax/$name",
        ( defined $query ? ( query => $query ) : () ) );
};
my $token_req = sub {
    my ( $code, $query ) = @_;
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my $token = Developer::Dashboard::Codec::encode_payload($code);
    return $wire->( path => '/ajax',
        query => 'token=' . uri_escape($token) . ( $query ? "&$query" : '' ) );
};

# G1 captured CODE
for my $case (
    [ 'Chinese and cafe', 'codeout626',
        "CODE0: print 'OUT'.'626=$zh $cafe=END'.'626';", "OUT626=$zh $cafe=END626" ],
    [ 'flagged cafe alone', 'cafe626',
        q{CODE0: my $c626 = "caf\x{e9}"; utf8::upgrade($c626); print 'CAFE'.'626=' . $c626 . '=END'.'626';},
        "CAFE626=$cafe=END626" ],
    [ 'emoji', 'emo626',
        q{CODE0: print 'EMO'.'626=' . "\x{1F600}" . '=END'.'626';}, "EMO626=$emo=END626" ],
    [ 'cafe in a later print than Chinese', 'later626',
        q{CODE0: print 'FIRST'.'626=' . "\x{4e2d}\x{6587}" . ' '; my $c626 = "caf\x{e9}"; utf8::upgrade($c626); print 'LATE'.'626=' . $c626 . '=END'.'626';},
        "FIRST626=$zh LATE626=$cafe=END626" ],
    [ 'an overloaded object', 'ovl626',
        q{CODE0: { package Ov626; use overload q{""} => sub { "\x{4e2d}\x{6587}" . 'OV'.'626' }; } }
          . q{print 'OVL'.'626=', bless( {}, 'Ov626' ), '=END'.'626';},
        "OVL626=${zh}OV626=END626" ],
  )
{
    my ( $label, $id, $code, $want ) = @$case;
    my ( $response, $body, $error, $landed, $landing ) = $code_page->( $id, $code );
    ok( $landed && $response && $response->[0] == 200 && $once->( $body, $want )
          && $body !~ /Wide character/ && $body !~ /class="runtime-error"/
          && !$leaks->($body),
        "626 code: $label exact once on the 651 landing, 303 exact Location, CODE inert on the POST and once on the GET, no Wide line, no runtime error, no module line" )
      or diag $response ? "$landing; answered $response->[0]; exact " . ( index( $body, $want ) >= 0 ? 1 : 0 )
      . '; wide ' . ( $body =~ /Wide character/ ? 1 : 0 )
      . '; runtime ' . ( $body =~ /class="runtime-error"/ ? 1 : 0 )
      : 'died: ' . substr( $error // '', 0, 160 );
}
{
    my ( $response, $body, $error, $landed, $landing ) = $code_page->( 'ajaxsaved626',
        "CODE0: Ajax(jvar => 'window.x626', code => 'print 1', file => 'h626.pl', "
          . "singleton => '$zh', type => '$zh');" );
    ok( $landed && $response && $response->[0] == 200
          && ( index( $body, "dashboard_ajax_singleton_cleanup('$zh')" ) >= 0
            || $body =~ /dashboard_ajax_singleton_cleanup\('(?:\\u4e2d\\u6587)'\)/i )
          && ( () = $body =~ /%E4%B8%AD%E6%96%87/gi ) >= 2
          && $body !~ /%25E4%25B8%25AD/i
          && $body !~ /Wide character/ && $body !~ /class="runtime-error"/ && !$leaks->($body),
        '626 code: saved Ajax cleanup name exact on the 651 landing, 303 exact Location, CODE inert on the POST and once on the GET, no Wide runtime error or module line' )
      or diag $response ? "$landing; answered $response->[0]; wide " . ( $body =~ /Wide character/ ? 1 : 0 )
      : 'died: ' . substr( $error // '', 0, 160 );
}
# Controls that must stay green: raw bytes once, syswrite, invalid beside valid
for my $case (
    [ 'raw UTF-8 bytes once', 'raw626',
        q{CODE0: print "RAW626=\xe4\xb8\xad\xe6\x96\x87=END626";}, "RAW626=$zh=END626" ],
    [ 'plain syswrite and a later block', 'sys626',
        q{CODE0: syswrite( STDOUT, 'SYS626-ok' );}, 'SYS626-ok' ],
  )
{
    my ( $label, $id, $code, $want ) = @$case;
    my ( $response, $body, $error, $landed, $landing ) = $code_page->( $id, $code,
        $id eq 'sys626' ? q{CODE1: print 'LATER626-ok';} : () );
    ok( $landed && $response && $response->[0] == 200 && $once->( $body, $want )
          && ( $id ne 'sys626' || index( $body, 'LATER626-ok' ) >= 0 )
          && $body !~ /class="runtime-error"/,
        "626 code control: $label, on the 651 landing with CODE inert on the POST and once on the GET" )
      or diag "$landing; answered " . ( $response ? $response->[0] : 'none' );
}
{
    my ( $response, $body, $error, $landed, $landing ) = $code_page->( 'mix626',
        q{CODE0: print "MIX626=\xe4\xb8\xad\xe6\x96\x87\xff=END626";} );
    ok( $landed && $response && $response->[0] == 200 && $body =~ /MIX626=\Q$zh\E.{0,2}=END626/s
          && $body !~ /class="runtime-error"/,
        '626 code: an invalid byte beside valid Chinese never loses the valid text or raises an error, on the 651 landing with CODE inert on the POST and once on the GET' )
      or diag "$landing; answered " . ( $response ? $response->[0] : 'none' );
}

# G2 CODE stderr and warning discipline
for my $case (
    [ 'Chinese on STDERR', 'errzh626',
        q{CODE0: print STDERR 'ERR'.'626=' . "\x{4e2d}\x{6587}" . '=END'.'626'; print 'ok626';},
        "ERR626=$zh=END626" ],
    [ 'flagged cafe alone on STDERR', 'errcafe626',
        q{CODE0: my $c626 = "caf\x{e9}"; utf8::upgrade($c626); print STDERR 'ERRC'.'626=' . $c626 . '=END'.'626'; print 'ok626';},
        "ERRC626=$cafe=END626" ],
    [ 'emoji on STDERR', 'erremo626',
        q{CODE0: print STDERR 'ERRE'.'626=' . "\x{1F600}" . '=END'.'626'; print 'ok626';},
        "ERRE626=$emo=END626" ],
  )
{
    my ( $label, $id, $code, $want ) = @$case;
    my ( $response, $body, $error, $landed, $landing ) = $code_page->( $id, $code );
    ok( $landed && $response && $response->[0] == 200
          && $body =~ /class="runtime-error">[^<]*\Q$want\E/
          && index( $body, 'ok626' ) >= 0
          && $body !~ /class="runtime-error">[^<]*ok626/
          && $body !~ /Wide character/ && !$leaks->($body),
        "626 code: $label exact in errors on the 651 landing, CODE inert on the POST and once on the GET, no Wide or module line" )
      or diag $response ? "$landing; answered $response->[0]; exact " . ( index( $body, $want ) >= 0 ? 1 : 0 )
      . '; wide ' . ( $body =~ /Wide character/ ? 1 : 0 ) : 'died: ' . substr( $error // '', 0, 160 );
}
{
    my ( $response, $body, $error, $landed, $landing ) = $code_page->( 'warn626',
        q{CODE0: print 'W' . '626=' . "\x{4e2d}\x{6587}" . '=END626'; warn 'USER'.'626-warning' . chr(10);} );
    ok( $landed && $response && $response->[0] == 200 && index( $body, "W626=$zh=END626" ) >= 0 && index( $body, 'USER626-warning' ) >= 0
          && $body !~ /Wide character/,
        '626 code: a genuine user warning still shows beside Chinese output on the 651 landing, CODE inert on the POST and once on the GET, only the Wide line is disciplined' )
      or diag "$landing; answered " . ( $response ? $response->[0] : 'none' )
      . '; user ' . ( index( $body, "W626=$zh=END626" ) >= 0 && index( $body, 'USER626-warning' ) >= 0 ? 1 : 0 )
      . '; wide ' . ( $body =~ /Wide character/ ? 1 : 0 );
}

# G3 transient streamed, G4 saved child
my $param_code = q{print 'P626='; print( params()->{q} // '' ); print ' '; print( params()->{c} // '' ); print '=END626';};
my $q_zh_cafe = 'q=' . uri_escape_utf8($zh) . '&c=' . uri_escape_utf8($cafe);
for my $case (
    [ 'transient streamed parameters', sub { $token_req->( $param_code, $q_zh_cafe ) },
        "P626=$zh $cafe=END626" ],
    [ 'saved child parameters', sub { $saved->( 'child626.pl', $param_code, $q_zh_cafe ) },
        "P626=$zh $cafe=END626" ],
    [ 'transient cafe-alone parameter',
        sub { $token_req->( q{print 'C626=' . ( params()->{c} // '' ) . '=END626';},
            'c=' . uri_escape_utf8($cafe) ) }, "C626=$cafe=END626" ],
    [ 'saved cafe-alone parameter',
        sub { $saved->( 'cafe626.pl', q{print 'C626=' . ( params()->{c} // '' ) . '=END626';},
            'c=' . uri_escape_utf8($cafe) ) }, "C626=$cafe=END626" ],
    [ 'transient printf flagged',
        sub { $token_req->( q{printf 'PF626=%s=END626', params()->{q} // '';},
            'q=' . uri_escape_utf8($zh) ) }, "PF626=$zh=END626" ],
    [ 'transient raw bytes whole on the wire',
        sub { $token_req->( q{print "RAW626=\xe4\xb8\xad\xe6\x96\x87\xff=END626";} ) },
        undef ],
    [ 'saved ASCII control', sub { $saved->( 'ascii626.pl', q{print 'A626-ok';} ) }, 'A626-ok' ],
  )
{
    my ( $label, $run, $want ) = @$case;
    my ( $status, $bytes, $error, $ctype, $meta ) = $run->();
    my $want_bytes = defined $want ? encode( 'UTF-8', $want )
      : "RAW626=\xe4\xb8\xad\xe6\x96\x87\xff=END626";
    ok( $meta && $meta->{streamed} && $meta->{chunks} >= 1 && defined $meta->{committed} && $meta->{begin_calls} >= 1
          && defined $status && $status == 200 && ( $error // '' ) eq ''
          && ( $ctype // '' ) =~ /charset=utf-8/i
          && $count->( $bytes, $want_bytes ) == 1
          && index( $bytes, encode( 'UTF-8', "\xe4\xb8\xad\xe6\x96\x87" ) ) < 0
          && $bytes !~ /Wide character/
          && ( !defined $want || defined eval { decode( 'UTF-8', $bytes, FB_CROAK ) } ),
        "626 ajax: $label, valid UTF-8 once or raw whole, no Wide line, no wide chunk death" )
      or diag 'answered ' . ( $status // 'none' ) . '; hex '
      . unpack( 'H*', substr( $bytes, 0, 100 ) ) . '; ' . substr( $error // '', 0, 160 );
}

# G5 literal and source: valid UTF-8 source decoded
my $lit = "print 'LIT626=$zh ' . ( params()->{q} // '' ) . '=END626';";
for my $case (
    [ 'saved literal with parameter',
        sub { $saved->( 'lit626.pl', $lit, 'q=' . uri_escape_utf8($zh) ) },
        "LIT626=$zh $zh=END626" ],
    [ 'token literal with parameter',
        sub { $token_req->( $lit, 'q=' . uri_escape_utf8($zh) ) },
        "LIT626=$zh $zh=END626" ],
    [ 'saved literal alone, the control',
        sub { $saved->( 'litalone626.pl', "print 'LONE626=$zh=END626';" ) },
        "LONE626=$zh=END626" ],
  )
{
    my ( $label, $run, $want ) = @$case;
    my ( $status, $bytes, $error, $ctype, $meta ) = $run->();
    ok( $meta && $meta->{streamed} && $meta->{chunks} >= 1 && defined $meta->{committed} && $meta->{begin_calls} >= 1
          && defined $status && $status == 200 && ( $error // '' ) eq ''
          && ( $ctype // '' ) =~ /charset=utf-8/i
          && $count->( $bytes, encode( 'UTF-8', $want ) ) == 1
          && index( $bytes, encode( 'UTF-8', "\xe4\xb8\xad\xe6\x96\x87" ) ) < 0
          && $bytes !~ /Wide character/,
        "626 ajax: $label exact, never the literal upgraded to mojibake" )
      or diag 'answered ' . ( $status // 'none' ) . '; hex '
      . unpack( 'H*', substr( $bytes, 0, 100 ) ) . '; ' . substr( $error // '', 0, 160 );
}

# Attack round: over-filtering controls, saved controls, mixed
# list, saved printf/cafe literal, POST parameters.
for my $case (
    [ 'user Wide phrase on STDOUT survives', 'own626',
        q{CODE0: print 'Wide character is my own text 626';} ],
    [ 'user Wide phrase on STDERR survives', 'ownerr626',
        q{CODE0: print STDERR 'Wide character is my own text 626'; print 'ok626';} ],
  )
{
    my ( $label, $id, $code ) = @$case;
    my ( $response, $body, $error, $landed, $landing ) = $code_page->( $id, $code );
    ok( $landed && $response && $response->[0] == 200
          && index( $body, 'Wide character is my own text 626' ) >= 0,
        "626 code: $label exact on the 651 landing, CODE inert on the POST and once on the GET, discipline never deletes user text" )
      or diag "$landing; answered " . ( $response ? $response->[0] : 'none' );
}
{
    # Split per Amara's fault and Ryan 19 Dec 2026, ticket 626
    # comment 7868255822. Gating half, inside grounds 2-8: a real
    # die beside Chinese still shows its own message and warning
    # discipline adds no Wide line. Unruled half: stdout kept or
    # discarded on die is outside 626; stdout is not a separate
    # gate, so that demand alone is TODO. TODO-pass must be
    # reported, never silent.
    my ( $response, $body, $error, $landed, $landing ) = $code_page->( 'die626',
        q{CODE0: print 'D' . '626=' . "\x{4e2d}\x{6587}" . '=END626'; die 'USER' . 'DIE626' . chr(10);} );
    # Status contract (Maya, 19 Dec 2026): a CODE die is a 200
    # page carrying one runtime error, probed at this head, never
    # a 500, a duplicated message or a path leak. Prior stdout
    # stays the TODO below per Ryan's ruling, not re-gated here.
    # The landing demand stands in this gating cell alone: the
    # TODO below judges only the unruled stdout half, so a TODO
    # can never mask a broken road.
    ok( $landed && $response && $response->[0] == 200
          && $count->( $body, 'USERDIE626' ) == 1
          && $body =~ /class="runtime-error">[^<]*USERDIE626/
          && $body !~ /Wide character in/ && !$leaks->($body),
        '626 code: a real die beside Chinese is 200 on the 651 landing, CODE inert on the POST and once on the GET, its message exact once in errors, no Wide or path leak' )
      or diag "$landing; answered " . ( $response ? $response->[0] : 'none' )
      . '; die ' . ( index( $body, 'USERDIE626' ) >= 0 ? 1 : 0 )
      . '; wide ' . ( $body =~ /Wide character in/ ? 1 : 0 );
    {
        local $TODO = 'stdout on die unruled, non-gating for 626 (Ryan 19 Dec 2026)';
        ok( $response && index( $body, "D626=$zh=END626" ) >= 0,
            '626 code: stdout printed before the die is kept' )
          or diag 'zh ' . ( index( $body, "D626=$zh=END626" ) >= 0 ? 1 : 0 );
    }
}
my $ajax_ok = sub {
    my ( $label, $run, $want_bytes, $raw ) = @_;
    my ( $status, $bytes, $error, $ctype, $meta ) = $run->();
    ok( $meta && $meta->{streamed} && $meta->{chunks} >= 1 && defined $meta->{committed} && $meta->{begin_calls} >= 1
          && defined $status && $status == 200 && ( $error // '' ) eq ''
          && ( $ctype // '' ) =~ /charset=utf-8/i
          && $count->( $bytes, $want_bytes ) == 1
          && index( $bytes, encode( 'UTF-8', "\xe4\xb8\xad\xe6\x96\x87" ) ) < 0
          && $bytes !~ /Wide character in/
          && index( $bytes, encode( 'UTF-8', "\x{FFFD}" ) ) < 0
          && ( $raw || defined eval { decode( 'UTF-8', $bytes, FB_CROAK ) } ),
        "626 ajax: $label" )
      or diag 'answered ' . ( $status // 'none' ) . '; ctype ' . ( $ctype // '' )
      . '; hex ' . unpack( 'H*', substr( $bytes, 0, 120 ) ) . '; ' . substr( $error // '', 0, 160 );
};
$ajax_ok->( 'saved raw bytes plus ff whole, no encoding layer',
    sub { $saved->( 'sraw626.pl', q{print "SRAW626=\xe4\xb8\xad\xe6\x96\x87\xff=END626";} ) },
    "SRAW626=\xe4\xb8\xad\xe6\x96\x87\xff=END626", 1 );
$ajax_ok->( 'saved plain syswrite',
    sub { $saved->( 'ssys626.pl', q{syswrite( STDOUT, 'SSYS626-ok=END626' );} ) },
    'SSYS626-ok=END626', 0 );
{
    my ( $status, $bytes, $error, $ctype, $meta ) = $saved->( 'smix626.pl',
        q{print "SMIX626=\xe4\xb8\xad\xe6\x96\x87\xff=END626";} );
    ok( $meta && $meta->{streamed} && $meta->{chunks} >= 1 && defined $meta->{committed} && $meta->{begin_calls} >= 1
          && defined $status && $status == 200 && ( $error // '' ) eq ''
          && $bytes =~ /SMIX626=\xe4\xb8\xad\xe6\x96\x87.{0,3}=END626/s,
        '626 ajax: saved invalid byte beside valid Chinese keeps both halves' )
      or diag 'hex ' . unpack( 'H*', substr( $bytes, 0, 120 ) );
}
$ajax_ok->( 'saved printf flagged',
    sub { $saved->( 'spf626.pl', q{printf 'SPF626=%s=END626', params()->{q} // '';},
        'q=' . uri_escape_utf8($zh) ) },
    encode( 'UTF-8', "SPF626=$zh=END626" ), 0 );
$ajax_ok->( 'saved cafe literal beside parameter',
    sub { $saved->( 'slitcafe626.pl',
        "print 'SLC626=$cafe ' . ( params()->{q} // '' ) . '=END626';",
        'q=' . uri_escape_utf8($zh) ) },
    encode( 'UTF-8', "SLC626=$cafe $zh=END626" ), 0 );
$ajax_ok->( 'transient mixed flagged and raw in one print list',
    sub { $token_req->( q{print 'MIXL626=', params()->{q} // '', " \xe4\xb8\xad\xe6\x96\x87=END626";},
        'q=' . uri_escape_utf8($zh) ) },
    encode( 'UTF-8', "MIXL626=$zh $zh=END626" ), 0 );
# POST body parameters, saved face
{
    open my $fh, '>', "$root/ajax/post626.pl" or die $!;
    binmode $fh; print {$fh} q{print 'POST626=' . ( params()->{q} // '' ) . '=END626';}; close $fh;
    $ajax_ok->( 'saved POST body non-ASCII parameter',
        sub { $wire->( path => '/ajax/post626.pl', method => 'POST',
            body => 'q=' . uri_escape_utf8($zh) ) },
        encode( 'UTF-8', "POST626=$zh=END626" ), 0 );
}

# Maya round, 19 Dec 2026. Chunk boundaries: a multibyte
# sequence split inside itself and one ending exactly at a
# boundary, on every carrier. Raw bytes are the only honest
# split-inside staging, a flagged Perl character is a unit.
# Mutant checked: decoding "SP626=\xe4" and "\xb8\xad" per chunk
# gives ef bf bd three times, so a per-chunk decode fix reds the
# exact-once and no-FFFD demands below. The raw split cells are
# green today, regression controls against that fix shape, named
# as such; the flagged boundary cell reds on the wide death.
# Staging is the premise (separate prints, a delayed second
# syswrite, the 8192 sysread straddle); observed output chunks
# are not pinned, because buffering a partial sequence whole is
# a correct fix.
for my $case (
    [ 'split inside the sequence across prints', 'splitc626',
        q{CODE0: print 'SC' . "626=\xe4"; print "\xb8\xad\xe6\x96\x87=END" . '626';},
        "SC626=$zh=END626" ],
    [ 'character ending exactly at a print boundary', 'boundc626',
        q{CODE0: print 'BC' . "626=\xe4\xb8\xad\xe6\x96\x87"; print " caf\xc3\xa9=END" . '626';},
        "BC626=$zh $cafe=END626" ],
  )
{
    my ( $label, $id, $code, $want ) = @$case;
    my ( $response, $body, $error, $landed, $landing ) = $code_page->( $id, $code );
    ok( $landed && $response && $response->[0] == 200 && $once->( $body, $want )
          && index( $body, "\x{FFFD}" ) < 0
          && $body !~ /Wide character/ && $body !~ /class="runtime-error"/,
        "626 code chunk boundary: $label, exact once with trailing marker on the 651 landing, CODE inert on the POST and once on the GET, no FFFD" )
      or diag $response ? "$landing; answered $response->[0]; exact " . ( index( $body, $want ) >= 0 ? 1 : 0 )
      . '; fffd ' . ( index( $body, "\x{FFFD}" ) >= 0 ? 1 : 0 )
      : 'died: ' . substr( $error // '', 0, 160 );
}
$ajax_ok->( 'transient split inside the sequence across prints, exact once, no FFFD',
    sub { $token_req->( q{print "SP626=\xe4"; print "\xb8\xad\xe6\x96\x87=END626";} ) },
    "SP626=\xe4\xb8\xad\xe6\x96\x87=END626", 0 );
$ajax_ok->( 'transient flagged characters ending at print boundaries',
    sub { $token_req->(
        q{print 'BT626=' . ( params()->{q} // '' ); print ' ' . ( params()->{c} // '' ) . '=END626';},
        $q_zh_cafe ) },
    encode( 'UTF-8', "BT626=$zh $cafe=END626" ), 0 );
$ajax_ok->( 'saved split inside the sequence, delayed second syswrite, exact once, no FFFD',
    sub { $saved->( 'ssplit626.pl',
        q{syswrite( STDOUT, "SS626=\xe4" ); select( undef, undef, undef, 0.3 );}
          . q{ syswrite( STDOUT, "\xb8\xad\xe6\x96\x87=END626" );} ) },
    "SS626=\xe4\xb8\xad\xe6\x96\x87=END626", 0 );
$ajax_ok->( 'saved character ending exactly at a syswrite boundary',
    sub { $saved->( 'sbound626.pl',
        q{syswrite( STDOUT, "SB626=\xe4\xb8\xad\xe6\x96\x87" ); select( undef, undef, undef, 0.3 );}
          . q{ syswrite( STDOUT, " caf\xc3\xa9=END626" );} ) },
    "SB626=\xe4\xb8\xad\xe6\x96\x87 caf\xc3\xa9=END626", 0 );
{
    # The saved streamer sysreads 8192 bytes. Marker 7 plus 8184
    # padding puts the first byte of the Chinese sequence at byte
    # 8192, straddling that read when it fills; exact whole bytes
    # and exact length are demanded either way, so a shorter pipe
    # read on another leg cannot false-red it.
    my $want = 'BIG626=' . ( 'x' x 8184 ) . "\xe4\xb8\xad\xe6\x96\x87=END626";
    my ( $status, $bytes, $error, $ctype, $meta ) = $saved->( 'sbig626.pl',
        q{syswrite( STDOUT, 'BIG626=' . ( 'x' x 8184 ) . "\xe4\xb8\xad\xe6\x96\x87=END626" );} );
    ok( $meta && $meta->{streamed} && $meta->{chunks} >= 1 && defined $meta->{committed} && $meta->{begin_calls} >= 1
          && defined $status && $status == 200 && ( $error // '' ) eq ''
          && $bytes eq $want
          && index( $bytes, encode( 'UTF-8', "\x{FFFD}" ) ) < 0
          && $bytes !~ /Wide character in/,
        '626 ajax: saved sequence straddling the 8192 sysread, whole bytes exact, no FFFD' )
      or diag 'answered ' . ( $status // 'none' ) . '; length ' . length($bytes)
      . ' want ' . length($want) . '; tail ' . unpack( 'H*', substr( $bytes, -24 ) )
      . '; ' . substr( $error // '', 0, 160 );
}

# Die after non-ASCII, ruling A (Ryan, 20 Dec 2026): 656 stands.
# Ordinary Ajax buffered whole, output before death answers
# committed 500 with partial dropped; singleton different road,
# not claimed here. Non-ASCII stays judged in warn and die message.
for my $case (
    [ 'transient die after Chinese', 'TD626=',
        sub { $token_req->( q{print 'TD626=' . ( params()->{q} // '' ) . '=END626'; warn "WARN626 \x{4e2d}\n"; die "USERDIE626 \x{4e2d}\x{6587}\n";},
            'q=' . uri_escape_utf8($zh) ) } ],
    [ 'saved die after Chinese', 'SD626=',
        sub { $saved->( 'sdie626.pl',
            q{print 'SD626=' . ( params()->{q} // '' ) . '=END626'; warn "WARN626 \x{4e2d}\n"; die "USERDIE626 \x{4e2d}\x{6587}\n";},
            'q=' . uri_escape_utf8($zh) ) } ],
  )
{
    my ( $label, $marker, $run ) = @$case;
    my ( $status, $bytes, $error, $ctype, $meta ) = $run->();
    ok( $meta && $meta->{streamed} && $meta->{chunks} >= 1 && defined $meta->{committed} && $meta->{begin_calls} >= 1
          && defined $status && $status == 500
          && defined $meta->{committed} && $meta->{committed} == 500
          && ( $error // '' ) eq ''
          && index( $bytes, $marker ) < 0 && index( $bytes, '=END626' ) < 0
          && $count->( $bytes, encode( 'UTF-8', "USERDIE626 $zh" ) ) == 1
          && $count->( $bytes, encode( 'UTF-8', "WARN626 \x{4e2d}" ) ) == 1
          && $bytes !~ /Wide character in/ && !$leaks->($bytes)
          && defined eval { decode( 'UTF-8', $bytes, FB_CROAK ) },
        "626 ajax: $label committed 500, partial dropped, Chinese warn and die exact once" )
      or diag 'answered ' . ( $status // 'none' ) . '; committed '
      . ( $meta->{committed} // 'none' ) . '; hex '
      . unpack( 'H*', substr( $bytes, 0, 200 ) ) . '; ' . substr( $error // '', 0, 160 );
}

# Q round, PR691 19 Dec 2026: the discipline regex
# /\AWide character in \w+ at / also swallows a user warn
# spelling that shape. Standing cells 24/25 only PRINT those
# words, never warn them, so they never judged this. Q's own
# suggested regex (at .+ line \d+) still swallows the first
# and third shapes below, because Perl appends " at FILE
# line N." to a warn without a newline and .+ eats the
# user's own words: probed, not adopted. Honest contract:
# Perl's own line is disciplined, a user warning stands
# exact. Named limit, not pinned either way: a user warn
# forging Perl's exact format at its own actual location
# (file, line, period, newline) is indistinguishable from
# Perl's own line in a text handler.
for my $case (
    [ 'user warn naming its own function', 'qwarn626',
        q{warn 'Wide character in ' . 'my_function at work 626';},
        'Wide character in my_function at work 626' ],
    [ 'user warn print at line 5, newline ended', 'qwarnb626',
        q{warn 'Wide character in ' . "print at line 5\n";},
        'Wide character in print at line 5' ],
    [ 'user warn print at line 5, location appended by Perl', 'qwarnc626',
        q{warn 'Wide character in ' . 'print at line 5 626';},
        'Wide character in print at line 5 626' ],
  )
{
    my ( $label, $id, $warn, $phrase ) = @$case;
    my ( $response, $body, $error, $landed, $landing ) = $code_page->( $id,
        q{CODE0: print 'Q' . '626=' . "\x{4e2d}\x{6587}" . '=END626'; } . $warn );
    ok( $landed && $response && $response->[0] == 200
          && index( $body, "Q626=$zh=END626" ) >= 0
          && $count->( $body, $phrase ) == 1
          && $count->( $body, 'Wide character in' ) == 1,
        "626 code: $label stands exact once on the 651 landing, CODE inert on the POST and once on the GET, Perl's own Wide line still disciplined" )
      or diag "$landing; answered " . ( $response ? $response->[0] : 'none' )
      . '; phrase ' . $count->( $body, $phrase )
      . '; wide lines ' . $count->( $body, 'Wide character in' );
}
for my $case (
    [ 'transient user warn naming its own function',
        sub { $token_req->( q{print 'TQ626=' . ( params()->{q} // '' ) . '=END626'; warn 'Wide character in ' . "my_function at work 626\n";},
            'q=' . uri_escape_utf8($zh) ) }, "TQ626=$zh=END626" ],
    [ 'saved user warn naming its own function',
        sub { $saved->( 'qwarn626.pl',
            q{print 'SQ626=' . ( params()->{q} // '' ) . '=END626'; warn 'Wide character in ' . "my_function at work 626\n";},
            'q=' . uri_escape_utf8($zh) ) }, "SQ626=$zh=END626" ],
  )
{
    my ( $label, $run, $want ) = @$case;
    my ( $status, $bytes, $error, $ctype, $meta ) = $run->();
    ok( $meta && $meta->{streamed} && $meta->{chunks} >= 1 && defined $meta->{committed} && $meta->{begin_calls} >= 1
          && defined $status && $status == 200 && ( $error // '' ) eq ''
          && $count->( $bytes, encode( 'UTF-8', $want ) ) == 1
          && $count->( $bytes, 'Wide character in my_function at work 626' ) == 1
          && $count->( $bytes, 'Wide character in' ) == 1,
        "626 ajax: $label stands exact once beside Chinese" )
      or diag 'answered ' . ( $status // 'none' ) . '; hex '
      . unpack( 'H*', substr( $bytes, 0, 160 ) ) . '; ' . substr( $error // '', 0, 160 );
}

# Q round 2 (19 Dec 2026): _run_single_block never decoded its
# source, where the streamed and saved-child roads do. Saved and
# skill pages and form instructions reach it flagged already, so
# the reachable face is the transient token: decode_payload hands
# back gunzip bytes whole. A Chinese or cafe literal in captured
# token CODE beside flagged text must stand exact, never its
# bytes upgraded byte by byte.
for my $case (
    [ 'token CODE Chinese literal beside flagged text',
        "CODE0: print 'TOK'.'626=$zh ' . \"\\x{4e2d}\\x{6587}\" . '=END626';",
        "TOK626=$zh $zh=END626" ],
    [ 'token CODE cafe literal beside flagged text',
        "CODE0: print 'TOKC'.'626=$cafe ' . \"\\x{4e2d}\\x{6587}\" . '=END626';",
        "TOKC626=$cafe $zh=END626" ],
  )
{
    my ( $label, $block, $want ) = @$case;
    local $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} = 1;
    my $instruction = "TITLE: T626\n$sep\n$block\n$sep\nHTML: <p>tok-mk</p>\n";
    my $token = Developer::Dashboard::Codec::encode_payload($instruction);
    my ( $response, $error ) = $request->( path => '/',
        query => 'mode=render&token=' . uri_escape($token) );
    my $body = $response ? $as_text->( $response->[2] ) : '';
    ok( $response && $response->[0] == 200 && ( $error // '' ) eq ''
          && $once->( $body, $want )
          && $count->( $body, 'Wide character in' ) == 0,
        "626 code: $label exact once, never mojibake" )
      or diag 'answered ' . ( $response ? $response->[0] : 'none' )
      . '; want count ' . $count->( $body, $want )
      . '; body ' . substr( $body, 0, 300 );
}

# Q 20 Dec: a second close. The contract in StreamHandle is the
# real handle's own answer, never an invented one, and a real
# Perl handle answers a second close false with EBADF - so
# "close or die" dies on a real handle too, and returning 1 would
# be the deviation. What was true in the finding: the tied face
# left $! stale (Illegal seek observed), so the death named the
# wrong fault. False plus EBADF, and the first close truly closed.
{
    require Errno; require Symbol; require Developer::Dashboard::PageRuntime::StreamHandle;
    pipe my $reader626, my $writer626 or die "pipe626: $!";
    my $tied626 = Symbol::gensym();
    tie *$tied626, 'Developer::Dashboard::PageRuntime::StreamHandle',
      real => $writer626;
    print {$tied626} "CLOSE626\n";
    my $first626  = close $tied626;
    $! = 0;
    my $second626 = close $tied626;
    my $errno626  = $! + 0;
    my $got626    = do { local $/; <$reader626> };
    close $reader626;
    ok( $first626 && !$second626 && $errno626 == Errno::EBADF()
          && ( $got626 // '' ) eq "CLOSE626\n",
        '626 stream: second close is the real answer, false with EBADF' )
      or diag "first=" . ( $first626 // 'undef' ) . " second="
      . ( $second626 // 'undef' ) . " errno=$errno626 got=["
      . ( $got626 // '' ) . "]";
}

{
    # Writer-only (transient) face: no real descriptor, but a
    # repeat close must still answer as a closed handle, not
    # invented success forever. First close true, second false
    # with EBADF, $! cleared before so stale error cannot pass it.
    require Errno; require Symbol;
    my $sink626 = '';
    my $tied626 = Symbol::gensym();
    tie *$tied626, 'Developer::Dashboard::PageRuntime::StreamHandle',
      writer => sub { $sink626 .= $_[0] };
    print {$tied626} "WRITER626\n";
    my $first626 = close $tied626;
    $! = 0;
    my $second626 = close $tied626;
    my $errno626 = $! + 0;
    ok( $first626 && !$second626 && $errno626 == Errno::EBADF()
          && $sink626 eq "WRITER626\n",
        '626 stream: writer-only second close false with EBADF' )
      or diag "first=" . ( $first626 // 'undef' ) . " second="
      . ( $second626 // 'undef' ) . " errno=$errno626 sink=[$sink626]";
}

{
    # Write after close: a real Perl handle answers false with
    # EBADF for print and syswrite alike, and nothing is delivered.
    require Errno; require Symbol;
    my $sink626 = '';
    my $tied626 = Symbol::gensym();
    tie *$tied626, 'Developer::Dashboard::PageRuntime::StreamHandle',
      writer => sub { $sink626 .= $_[0] };
    print {$tied626} "BEFORE626\n";
    close $tied626;
    $! = 0; my $p626 = print {$tied626} "AFTER626\n"; my $pe626 = $! + 0;
    $! = 0; my $s626 = syswrite $tied626, "AFTER626\n"; my $se626 = $! + 0;
    ok( !$p626 && $pe626 == Errno::EBADF() && !defined $s626
          && $se626 == Errno::EBADF() && $sink626 eq "BEFORE626\n",
        '626 stream: writer-only write after close false EBADF, nothing delivered' )
      or diag "print=" . ( $p626 // 'undef' ) . "/$pe626 sys="
      . ( $s626 // 'undef' ) . "/$se626 sink=[$sink626]";

    pipe my $r626, my $w626 or die $!;
    my $rt626 = Symbol::gensym();
    tie *$rt626, 'Developer::Dashboard::PageRuntime::StreamHandle',
      real => $w626, fd => fileno $w626;
    print {$rt626} "BEFORE626\n";
    close $rt626;
    $! = 0; my $rp626 = print {$rt626} "AFTER626\n"; my $rpe626 = $! + 0;
    $! = 0; my $rs626 = syswrite $rt626, "AFTER626\n"; my $rse626 = $! + 0;
    my $got626 = do { local $/; <$r626> } // '';
    ok( !$rp626 && $rpe626 == Errno::EBADF() && !defined $rs626
          && $rse626 == Errno::EBADF() && $got626 eq "BEFORE626\n",
        '626 stream: real write after close false EBADF, nothing delivered' )
      or diag "print=" . ( $rp626 // 'undef' ) . "/$rpe626 sys="
      . ( $rs626 // 'undef' ) . "/$rse626 got=[$got626]";
}

{
    # Whole closed-handle surface, probed against a real closed
    # pipe and file (Perl 5.40.5): print/printf/syswrite/binmode/
    # seek/read/sysread/getc false or undef with EBADF, tell -1
    # with EBADF, eof true, fileno undef, readline undef and an
    # EMPTY list, buffers untouched. $! cleared before every
    # face so stale error cannot pass a cell. Writer-only OPEN is
    # not pinned: a full tied handle was ruled out in writing,
    # issue 626 comment 7866091661; the real face reopens, below.
    require Errno; require Symbol;
    my $surface626 = sub {
        my ($h) = @_;
        no warnings;
        my %o;
        $! = 0; $o{printf} = printf {$h} "%s", "X626"; $o{printf_e} = $! + 0;
        $! = 0; $o{binmode} = binmode $h;               $o{binmode_e} = $! + 0;
        $! = 0; $o{seek} = seek $h, 0, 0;               $o{seek_e} = $! + 0;
        $! = 0; $o{tell} = tell $h;                      $o{tell_e} = $! + 0;
        $o{eof} = eof $h; $o{fileno} = fileno $h;
        my $b = 'OLD626';
        $! = 0; $o{read} = read $h, $b, 10;    $o{read_e} = $! + 0; $o{read_b} = $b;
        $b = 'OLD626';
        $! = 0; $o{sysread} = sysread $h, $b, 10; $o{sysread_e} = $! + 0; $o{sysread_b} = $b;
        $! = 0; $o{getc} = getc $h;            $o{getc_e} = $! + 0;
        $o{line} = scalar readline $h;
        my @lines = <$h>; $o{lines} = scalar @lines;
        return \%o;
    };
    my $real_answer626 = sub {
        my ($o) = @_;
        my $e = Errno::EBADF();
        return !$o->{printf} && $o->{printf_e} == $e
          && !$o->{binmode} && $o->{binmode_e} == $e
          && !$o->{seek} && $o->{seek_e} == $e
          && $o->{tell} == -1 && $o->{tell_e} == $e
          && $o->{eof} && !defined $o->{fileno}
          && !defined $o->{read} && $o->{read_e} == $e && $o->{read_b} eq 'OLD626'
          && !defined $o->{sysread} && $o->{sysread_e} == $e && $o->{sysread_b} eq 'OLD626'
          && !defined $o->{getc} && $o->{getc_e} == $e
          && !defined $o->{line} && $o->{lines} == 0;
    };
    my $spell626 = sub { join ' ', map { "$_=" . ( $_[0]{$_} // 'undef' ) } sort keys %{ $_[0] } };

    pipe my $r626, my $w626 or die $!;
    my $rt626 = Symbol::gensym();
    tie *$rt626, 'Developer::Dashboard::PageRuntime::StreamHandle',
      real => $w626, fd => fileno $w626;
    print {$rt626} "BEFORE626\n";
    close $rt626;
    my $ro626 = $surface626->($rt626);
    my $got626 = do { local $/; <$r626> } // '';
    ok( $real_answer626->($ro626) && $got626 eq "BEFORE626\n",
        '626 stream: real closed surface is the real answer whole' )
      or diag $spell626->($ro626) . " got=[$got626]";

    my $sink626 = '';
    my $wt626 = Symbol::gensym();
    tie *$wt626, 'Developer::Dashboard::PageRuntime::StreamHandle',
      writer => sub { $sink626 .= $_[0] };
    print {$wt626} "BEFORE626\n";
    close $wt626;
    my $wo626 = $surface626->($wt626);
    ok( $real_answer626->($wo626) && $sink626 eq "BEFORE626\n",
        '626 stream: writer-only closed surface is the real answer whole' )
      or diag $spell626->($wo626) . " sink=[$sink626]";

    # Open after close, real face: a real handle reopens and the
    # new destination takes the bytes; closed state must clear.
    my $file626 = "$home/reopen626.txt";
    my $opened626 = open $rt626, '>', $file626;
    my $printed626 = $opened626 ? print {$rt626} "AGAIN626\n" : undef;
    my $closed626 = $opened626 ? close $rt626 : undef;
    my $again626 = do { open my $q, '<', $file626 or return ''; local $/; <$q> } // '';
    ok( $opened626 && $printed626 && $closed626 && $again626 eq "AGAIN626\n",
        '626 stream: real handle reopens after close, bytes land' )
      or diag "open=" . ( $opened626 // 'undef' ) . " file=[$again626]";

    # Repeat close after that reopen is still EBADF, not success
    # carried from the first life.
    $! = 0; my $again_close626 = close $rt626; my $ace626 = $! + 0;
    ok( !$again_close626 && $ace626 == Errno::EBADF(),
        '626 stream: repeat close after reopen false with EBADF' )
      or diag "close=" . ( $again_close626 // 'undef' ) . "/$ace626";
}

{
    # Q round at 540eb4a46. Disconnect is TRUE and reachable:
    # the Dancer stream writer answers defined 0 when the client
    # has gone, transient stream_code_block ties STDOUT/STDERR
    # over that writer, and writer-only _emit/WRITE dropped the
    # answer - print and printf 1, syswrite its count - so user
    # code could never see the client leave. Pre-existing on
    # master, not a 626 regression, but this branch rewrote the
    # handle under "never an invented answer": a real broken
    # pipe answers undef with EPIPE for print and syswrite both
    # (probed). Writer undef or true stays success, so collectors
    # and the noop writer are not turned into disconnects.
    require Errno; require Symbol;
    my $gone626 = Symbol::gensym();
    tie *$gone626, 'Developer::Dashboard::PageRuntime::StreamHandle',
      writer => sub { 0 };
    $! = 0; my $gp626 = print {$gone626} "X626\n";   my $gpe626 = $! + 0;
    $! = 0; my $gf626 = printf {$gone626} "%s\n", 'Y626'; my $gfe626 = $! + 0;
    $! = 0; my $gs626 = syswrite $gone626, "Z626\n"; my $gse626 = $! + 0;
    ok( !$gp626 && $gpe626 == Errno::EPIPE()
          && !$gf626 && $gfe626 == Errno::EPIPE()
          && !defined $gs626 && $gse626 == Errno::EPIPE(),
        '626 stream: writer disconnect answers false with EPIPE, syswrite included' )
      or diag "print=" . ( $gp626 // 'undef' ) . "/$gpe626 printf="
        . ( $gf626 // 'undef' ) . "/$gfe626 syswrite=" . ( $gs626 // 'undef' ) . "/$gse626";

    my $kept626 = '';
    my $live626 = Symbol::gensym();
    tie *$live626, 'Developer::Dashboard::PageRuntime::StreamHandle',
      writer => sub { $kept626 .= $_[0]; return };
    my $lp626 = print {$live626} "A626\n";
    my $ls626 = syswrite $live626, "B626\n";
    my $one626 = Symbol::gensym();
    tie *$one626, 'Developer::Dashboard::PageRuntime::StreamHandle',
      writer => sub { $kept626 .= $_[0]; 1 };
    my $op626 = print {$one626} "C626\n";
    ok( $lp626 && $ls626 == 5 && $op626 && $kept626 eq "A626\nB626\nC626\n",
        '626 stream: writer undef or true stays success whole' )
      or diag "print=$lp626 syswrite=" . ( $ls626 // 'undef' ) . " kept=[$kept626]";

    # Layered handle, same Q round: :crlf stacked with an
    # encoding layer, either order. The character-layer guard
    # stands before byte assembly, so the layer spells its own
    # bytes exactly once and crlf still ends the line - never
    # assembled bytes re-encoded.
    my @stacked626;
    for my $mode626 ( '>:crlf:encoding(UTF-8)', '>:encoding(UTF-8):crlf' ) {
        my $buf626 = '';
        open my $fh626, $mode626, \$buf626 or die $!;
        my $th626 = Symbol::gensym();
        tie *$th626, 'Developer::Dashboard::PageRuntime::StreamHandle',
          real => $fh626, fd => -1;
        print {$th626} "\x{4e2d}\n";
        close $th626;
        push @stacked626, unpack( 'H*', $buf626 );
    }
    ok( "@stacked626" eq 'e4b8ad0d0a e4b8ad0d0a',
        '626 stream: crlf with encoding either order encodes exactly once' )
      or diag "stacked=@stacked626";
}

{
    # Hostile read 20 Dec 2026 at fb79c7415, two narrow faults.
    # (1) Partial write claimed success: _emit's real face did one
    # syswrite and answered 1 for any defined count, so a
    # nonblocking pipe took 65536 of 200000 bytes and the rest
    # vanished in silence; a real handle beside it answered undef
    # with EAGAIN. User code in the saved Ajax child can set STDOUT
    # nonblocking, and a signal-interrupted large blocking write is
    # the same shape. The fix loops until whole, retries EINTR, and
    # on EAGAIN or error answers undef with $! preserved. syswrite
    # itself keeps the real partial count (WRITE delegates), so no
    # cell here demands syswrite loop. (2) print of an undef part
    # lost its uninitialized warning, which master's join gave and
    # a real handle gives; the bytes beside it must still stand.
    # Location spelling is best effort, so only the warning's
    # substance is demanded, never its file or line.
    require Errno; require Symbol;
    SKIP: {
        skip 'nonblocking pipe is a POSIX face, Windows unjudged here', 1
          if $^O eq 'MSWin32';
        require Fcntl;
        pipe my $pr626, my $pw626 or die $!;
        binmode $pw626;
        my $fl626 = fcntl( $pw626, Fcntl::F_GETFL(), 0 );
        fcntl( $pw626, Fcntl::F_SETFL(), $fl626 | Fcntl::O_NONBLOCK() );
        my $ph626 = Symbol::gensym();
        tie *$ph626, 'Developer::Dashboard::PageRuntime::StreamHandle',
          real => $pw626, fd => fileno $pw626;
        my $total626 = 4_000_000;
        $! = 0;
        my $pok626 = print {$ph626} ( 'x' x $total626 );
        my $pe626 = $! + 0;
        my $fr626 = fcntl( $pr626, Fcntl::F_GETFL(), 0 );
        fcntl( $pr626, Fcntl::F_SETFL(), $fr626 | Fcntl::O_NONBLOCK() );
        my $gotp626 = 0;
        while (1) {
            my $n626 = sysread( $pr626, my $b626, 65536 );
            last if !$n626;
            $gotp626 += $n626;
        }
        ok( !$pok626
              && ( $pe626 == Errno::EAGAIN() || $pe626 == Errno::EWOULDBLOCK() )
              && $gotp626 > 0 && $gotp626 < $total626,
            '626 stream: partial nonblocking print answers false with EAGAIN, never success' )
          or diag "print=" . ( $pok626 // 'undef' ) . "/$pe626 got=$gotp626 of $total626";
        close $pr626;
    }

    # Control for the loop: a large print a file can take whole
    # still lands byte for byte, Chinese tail included, so looping
    # cannot truncate, repeat or re-spell the tail.
    my $bigfile626 = "$home/big626.bin";
    open my $bf626, '>:raw', $bigfile626 or die $!;
    my $bh626 = Symbol::gensym();
    tie *$bh626, 'Developer::Dashboard::PageRuntime::StreamHandle',
      real => $bf626, fd => fileno $bf626;
    my $bok626 = print {$bh626} ( 'y' x 1_000_000 ), "\x{4e2d}\n";
    close $bh626;
    my $big626 = do { open my $q, '<:raw', $bigfile626 or die $!; local $/; <$q> } // '';
    ok( $bok626 && $big626 eq ( 'y' x 1_000_000 ) . "\xe4\xb8\xad\n",
        '626 stream: large print taken whole lands byte for byte' )
      or diag "print=" . ( $bok626 // 'undef' ) . " bytes=" . length $big626;

    my $undef626;
    my $usink626 = '';
    my $uh626 = Symbol::gensym();
    tie *$uh626, 'Developer::Dashboard::PageRuntime::StreamHandle',
      writer => sub { $usink626 .= $_[0] };
    my @uwarn626;
    my $uok626 = do {
        local $SIG{__WARN__} = sub { push @uwarn626, $_[0] };
        print {$uh626} 'A626', $undef626, "B626\n";
    };
    my @cwarn626;
    do {
        local $SIG{__WARN__} = sub { push @cwarn626, $_[0] };
        print {$uh626} "C626\n";
    };
    ok( $uok626 && @uwarn626 == 1 && $uwarn626[0] =~ /uninitialized/
          && !@cwarn626 && $usink626 eq "A626B626\nC626\n",
        '626 stream: print undef warns uninitialized once, bytes beside whole, plain print silent' )
      or diag "warnings=[@uwarn626] control=[@cwarn626] sink=[$usink626]";

    my $ufile626 = "$home/undef626.txt";
    open my $uf626, '>:raw', $ufile626 or die $!;
    my $urh626 = Symbol::gensym();
    tie *$urh626, 'Developer::Dashboard::PageRuntime::StreamHandle',
      real => $uf626, fd => fileno $uf626;
    my @urwarn626;
    my $urok626 = do {
        local $SIG{__WARN__} = sub { push @urwarn626, $_[0] };
        print {$urh626} 'D626', $undef626, "E626\n";
    };
    close $urh626;
    my $ugot626 = do { open my $q, '<:raw', $ufile626 or die $!; local $/; <$q> } // '';
    ok( $urok626 && @urwarn626 == 1 && $urwarn626[0] =~ /uninitialized/
          && $ugot626 eq "D626E626\n",
        '626 stream: real face print undef warns uninitialized once, bytes whole' )
      or diag "warnings=[@urwarn626] file=[$ugot626]";
}

{
    # Build 1433 Windows t/1191-309, root cause 20 Dec 2026:
    # 626-caused. Master StreamHandle is writer-only PRINT/
    # PRINTF/CLOSE and the saved child is untied, so no layered
    # _emit stands there; 626 introduced the real tie. _emit
    # assembles $, and $\ into the bytes, then the layered road
    # prints them to the real handle with the separators still
    # in force, so $\ (and say's newline) lands twice. Linux
    # child pipes are unix,perlio and take syswrite; a :crlf
    # layer stages it on Linux exact, so Windows is not the
    # only judge. The whole separator class is pinned: printf
    # on a real handle ignores $\, yet _emit appends it on
    # every road. Exact wire bytes, nothing normalised.
    # t/1191-309 itself stays the Windows child pin, unweakened;
    # the child dup must also stand truly binary, which only
    # the Windows proof can judge.
    require Symbol;
    my $seq626 = 0;
    my $layered626 = sub {
        my ( $mode626, $code626 ) = @_;
        my $file626 = "$home/layered" . ++$seq626 . ".bin";
        open my $fh626, $mode626, $file626 or die $!;
        my $th626 = Symbol::gensym();
        tie *$th626, 'Developer::Dashboard::PageRuntime::StreamHandle',
          real => $fh626, fd => -1;
        $code626->($th626);
        close $th626;
        open my $r626, '<:raw', $file626 or die $!;
        local $/;
        return <$r626> // '';
    };
    my $say626 = sub {
        my ($t626) = @_;
        use feature 'say';
        say {$t626} 'SAY626';
        { local $, = '-F626-'; local $\ = '-R626';
          print {$t626} 'A626', 'B626'; }
        print {$t626} '=END626';
    };
    my $crlf626 = $layered626->( '>:crlf', $say626 );
    ok( $crlf626 eq "SAY626\r\nA626-F626-B626-R626=END626",
        '626 stream: crlf layer say and both separators exact once' )
      or diag 'hex=' . unpack( 'H*', $crlf626 );

    my $raw626 = $layered626->( '>:raw', $say626 );
    my $sys626 = $layered626->( '>:crlf', sub {
        my ($t626) = @_;
        syswrite( $t626, "S626\n" );
        print {$t626} "E626\n";
    } );
    ok( $raw626 eq "SAY626\nA626-F626-B626-R626=END626"
          && $sys626 eq "S626\nE626\r\n",
        '626 stream: raw control exact, syswrite walks past crlf as real' )
      or diag 'raw=' . unpack( 'H*', $raw626 ) . ' sys=' . unpack( 'H*', $sys626 );

    # printf ignores $\ on a real handle, every road.
    my @pf626;
    for my $mode626 ( '>:raw', '>:crlf', '>:crlf:encoding(UTF-8)' ) {
        push @pf626, unpack( 'H*', $layered626->( $mode626, sub {
            my ($t626) = @_;
            local $\ = '-R626';
            printf {$t626} "P626=%s", "\x{4e2d}";
        } ) );
    }
    my $wsink626 = '';
    my $wh626 = Symbol::gensym();
    tie *$wh626, 'Developer::Dashboard::PageRuntime::StreamHandle',
      writer => sub { $wsink626 .= $_[0]; 1 };
    { local $\ = '-R626'; printf {$wh626} "P626=%s", "\x{4e2d}"; }
    push @pf626, unpack( 'H*', $wsink626 );
    ok( "@pf626" eq join( ' ', ('503632363de4b8ad') x 4 ),
        '626 stream: printf ignores record separator as real, raw crlf encoding writer' )
      or diag "printf=@pf626";

    my $enc626 = $layered626->( '>:crlf:encoding(UTF-8)', sub {
        my ($t626) = @_;
        use feature 'say';
        say {$t626} 'SAY626';
        local $, = '-F626-'; local $\ = '-R626';
        print {$t626} "\x{4e2d}", 'B626';
    } );
    ok( $enc626 eq "SAY626\r\n\xe4\xb8\xad-F626-B626-R626",
        '626 stream: crlf encoding print separators and Chinese exact once' )
      or diag 'hex=' . unpack( 'H*', $enc626 );

    my $zh626 = $layered626->( '>:crlf', sub {
        my ($t626) = @_;
        local $\ = "\n";
        print {$t626} "\x{4e2d}\x{6587}";
    } );
    ok( $zh626 eq "\xe4\xb8\xad\xe6\x96\x87\r\n",
        '626 stream: crlf Chinese with newline record separator exact once' )
      or diag 'hex=' . unpack( 'H*', $zh626 );
}

done_testing();

=head1 RUN RECORD

19 Dec 2026, unfixed head 9e8c2e1f1 plus this paper, local
perlbrew Perl 5.40.5, whole file: plan 43, 18 ok, 24 real reds
exactly the 626 defects (cells 1-6, 10-18, 21, 22, 31-34, 38,
42, 43), cell 27 failing TODO, 0 skips, exit 24. Controls green
including raw bytes, invalid beside valid, user Wide phrase,
gating die cell 26 and chunk-boundary controls 35-37, 39-41.
Borrowed XS blib locally; proof rig builds its own and judges
all legs. No implementation release until re-attack PASS.

Q round 19 Dec 2026 at 6b26768c3: plan 48, cells 1-43 as
passed (27 failing TODO), new cells 44-48 red exactly: the
user warn vanished on CODE, transient and saved faces while
the Chinese stood, exit 5.

651 composition 19 Dec 2026: branch b42c57bae673 plain-merged
with master a93b6612b0f8, tree 3812a9bb4951, the CODE cells
re-seated on the 651 landing as the helper comment states, no
encoding demand moved. Whole file local perlbrew Perl 5.40.5:
plan 48, 47 ok, cell 27 failing TODO, 0 real reds, 0 skips,
exit 0. The landing gate is load-bearing, observed: a first
staging whose counter never wrote red all 21 CODE cells with
the encoding exact beside it. Master had moved on past
a93b6612b0f8 by the end of the run; the named heads stand as
judged, and the next composition re-judges.

=head1 RESIDUALS

Named, not pinned: a real socket (file syswrite is the same Perl
death), browser rendering, user
$SIG{__WARN__} and warnings FATAL, Latin-1 handler source on disk,
transient tied faces seek/binmode/syswrite (refusal words unruled),
streamed stderr shape, and the exact spelling of an invalid
capture byte. Windows child is binmoded where POSIX is not; proof
legs judge, skips named as skips. 657 owns params() in saved CODE,
so no cell here prints params from saved CODE.

=cut

__END__

=head1 NAME

t/1212-issue626-capture-encoding.t - captured and streamed encoding for CODE and Ajax, closed handles included

=head1 PURPOSE

Pin issue 626 in 70 cells. Captured CODE: Chinese, flagged
cafe alone, emoji, cafe in a later print than Chinese, an
overloaded object and a saved Ajax cleanup name stand exact
once on the page, with raw UTF-8 bytes, plain syswrite and
an invalid byte beside valid Chinese as controls that never
lose the valid text or raise a runtime error. STDERR carries
the same text exact in errors. Streamed Ajax on both carriers,
the transient writer in process and the saved child: flagged
parameters, cafe alone, printf, raw bytes whole on the wire,
valid UTF-8 source literals decoded beside parameters, a
mixed flagged and raw print list, a saved POST body parameter,
and sequences split inside themselves, ending exactly at a
print or syswrite boundary, or straddling the saved 8192
byte sysread, exact once with no replacement character.
Token CODE literals beside flagged text stand exact too. The
stream handle itself: a second close, writes after close and
the whole closed surface answer as a real Perl handle does,
false or undef with EBADF, tell -1, eof true, fileno undef,
readline undef and an empty list; a real handle reopens after
close and the new destination takes the bytes; a writer that
reports the client gone answers false with EPIPE, syswrite
included, while a writer answering undef or true stays
success; and crlf stacked with an encoding layer in either
order encodes exactly once. A partial
nonblocking print answers false with EAGAIN, never success,
a large print taken whole lands byte for byte, and print of
an undef part warns uninitialized once with the bytes beside
it whole, writer-only and real alike.

=head1 WHY IT EXISTS

Product-run code printed non-ASCII into captures and streams
that were neither character nor byte honest: Wide character
warnings reached the page, flagged text died or came back as
mojibake, valid UTF-8 literals were upgraded byte by byte
beside flagged parameters, and a wide streamed chunk died
where a socket syswrite dies. The ruled middle shape keeps
real handles, disciplines only Perl's own Wide warning line
in product-run code, encodes streamed output by the flag,
and decodes valid UTF-8 source. Discipline is where a lazy
fix over-filters, so a user's own Wide phrase on STDOUT and
STDERR, a genuine warning beside Chinese output, and user
warnings spelling the Wide shape with their own function or
line, newline ended or with Perl's location appended, all
stand exact on the CODE, transient and saved faces. Exact
once with the mojibake spelling absent is demanded, because
a substring pin passes on a doubled or mangled marker beside
a good one. Cell 27 is the one named exception: stdout
printed before a die is a failing TODO, unruled and
non-gating for 626, never a pass; the gating die cell beside
it demands the message exact once, 200, no Wide or path leak.

=head1 WHEN TO USE

When changing CODE capture, warning handling for product-run
code, source decoding, the transient or saved Ajax stream
roads, PageRuntime or its stream handle, the saved child
plumbing, or the save-then-redirect landing these CODE cells
ride. Also before claiming an encoding layer, a tied handle
or a per-chunk decode is a safe fix: the raw split, syswrite
and invalid-byte controls here are the cells such shapes red.

=head1 HOW TO USE

prove -Ilib -Iblib/lib -Iblib/arch t/1212-issue626-capture-encoding.t

The file stages its own temp home and drives the real
application handler in process, the saved Ajax face through
its real child; it needs no server, no browser and no
network. CODE cells judge the whole road, not only the page:
the save answers 303 to the exact Location, a counter on the
CODE line proves zero runs on the POST and exactly one on
the landing GET, and only that served Location is ever
followed. Streamed bodies are pushed through a real syswrite
to a file, so a wide chunk dies as it dies on a socket, and
the streamed premise, route taken and chunks emitted, is
asserted before any encoding demand; observed chunk
boundaries are deliberately not pinned, because buffering a
partial sequence whole is a correct fix. Closed-handle cells
clear the error number before every face, so a stale error
cannot pass a cell. Read the run record and residuals above
the end marker for what was ruled out and what is named but
not pinned; a TODO pass in cell 27 must be reported, never
accepted silently.

=head1 WHAT USES IT

The issue 626 cycle and every later change to capture or
streaming: these pins first, another pair attacks them, the
developer implements with the tests unchanged, the original
tester hostile-reads, then proof on all legs, reviewers and
the security scan. Reviewer rounds added cells here rather
than arguing in prose, the user warning shapes, token CODE
literals, the closed surface, disconnect and the layered
handle. The descriptor regression contract stays in
t/1191-issue612-play-after-typing.t, run beside this file
and never copied into it.

=head1 EXAMPLES

A CODE block printing Chinese and cafe, saved from the blank
editor and Played, answers 303 to the stored page; the
landing GET runs the code once, both markers stand exact
once with no Wide line, no runtime error and no module line,
and a user warning naming its own function in the Wide shape
survives exact while Perl's own line is disciplined.

A saved Ajax endpoint whose Chinese sequence straddles the
8192 byte sysread streams the whole bytes exact with no
replacement character, raw bytes with an invalid byte beside
valid Chinese keep both halves, and a die after Chinese
answers committed 500 with the partial text dropped and
the Chinese warn and die message exact once (ruling A).

A stream handle closed twice answers false with EBADF the
second time, print and syswrite after close deliver nothing,
the real face reopens and takes bytes again, and a writer
reporting the client gone makes print and syswrite answer
false with EPIPE so user code can see the disconnect.

=cut
