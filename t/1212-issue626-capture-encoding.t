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
use Test::More;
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
my $code_page = sub {
    my ( $id, @blocks ) = @_;
    my $instruction = "TITLE: T626\n$sep\nBOOKMARK: $id\n$sep\n"
      . join( "$sep\n", map { "$_\n" } @blocks )
      . "$sep\nHTML: <p>$id-mk</p>\n";
    my ( $response, $error ) = $request->(
        path => '/', method => 'POST',
        body => 'mode=render&instruction=' . uri_escape_utf8($instruction) );
    return ( $response, $response ? $as_text->( $response->[2] ) : '', $error );
};
# Wire bytes through a real syswrite to a file, as t/1191: a wide
# chunk dies here as it dies on a socket, named as such.
my $wire = sub {
    my (%args) = @_;
    my $r = eval { $app->handle( remote_addr => '127.0.0.1',
        headers => { host => '127.0.0.1' }, %args ) };
    return ( undef, '', $@ ) if !$r;
    my @chunks; my $stream_err = '';
    if ( ref( $r->[2] ) eq 'HASH' && ref( $r->[2]{stream} ) eq 'CODE' ) {
        eval { $r->[2]{stream}->( sub { push @chunks, $_[0] if defined $_[0] } ) };
        $stream_err = $@;
    } else { @chunks = ( $r->[2] // '' ) }
    my $file = File::Spec->catfile( $home, 'wire626.bin' );
    open my $wfh, '>', $file or die "wire: $!";
    binmode $wfh;
    my $written = eval { syswrite( $wfh, $_ ) for @chunks; 1 };
    my $write_err = $@; close $wfh;
    return ( $r->[0], $written ? $disk_bytes->($file) : '', $write_err || $stream_err, $r->[1] // '' );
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
    my ( $response, $body, $error ) = $code_page->( $id, $code );
    ok( $response && $response->[0] == 200 && $once->( $body, $want )
          && $body !~ /Wide character/ && $body !~ /class="runtime-error"/
          && !$leaks->($body),
        "626 code: $label exact once, no Wide line, no runtime error, no module line" )
      or diag $response ? "answered $response->[0]; exact " . ( index( $body, $want ) >= 0 ? 1 : 0 )
      . '; wide ' . ( $body =~ /Wide character/ ? 1 : 0 )
      . '; runtime ' . ( $body =~ /class="runtime-error"/ ? 1 : 0 )
      : 'died: ' . substr( $error // '', 0, 160 );
}
{
    my ( $response, $error ) = $request->(
        path => '/', method => 'POST',
        body => 'mode=render&instruction=' . uri_escape_utf8(
            "TITLE: T626\n$sep\nBOOKMARK: ajaxsaved626\n$sep\n"
              . "CODE0: Ajax(jvar => 'window.x626', code => 'print 1', file => 'h626.pl', "
              . "singleton => '$zh', type => '$zh');\n"
              . "$sep\nHTML: <p>ajaxsaved626-mk</p>\n" ) );
    my $body = $response ? $as_text->( $response->[2] ) : '';
    ok( $response && $response->[0] == 200
          && ( index( $body, "dashboard_ajax_singleton_cleanup('$zh')" ) >= 0
            || $body =~ /dashboard_ajax_singleton_cleanup\('(?:\\u4e2d\\u6587)'\)/i )
          && ( () = $body =~ /%E4%B8%AD%E6%96%87/gi ) >= 2
          && $body !~ /%25E4%25B8%25AD/i
          && $body !~ /Wide character/ && $body !~ /class="runtime-error"/ && !$leaks->($body),
        '626 code: saved Ajax cleanup name exact, no Wide runtime error or module line' )
      or diag $response ? "answered $response->[0]; wide " . ( $body =~ /Wide character/ ? 1 : 0 )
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
    my ( $response, $body ) = $code_page->( $id, $code,
        $id eq 'sys626' ? q{CODE1: print 'LATER626-ok';} : () );
    ok( $response && $response->[0] == 200 && $once->( $body, $want )
          && ( $id ne 'sys626' || index( $body, 'LATER626-ok' ) >= 0 )
          && $body !~ /class="runtime-error"/,
        "626 code control: $label" )
      or diag "answered " . ( $response ? $response->[0] : 'none' );
}
{
    my ( $response, $body ) = $code_page->( 'mix626',
        q{CODE0: print "MIX626=\xe4\xb8\xad\xe6\x96\x87\xff=END626";} );
    ok( $response && $response->[0] == 200 && $body =~ /MIX626=\Q$zh\E.{0,2}=END626/s
          && $body !~ /class="runtime-error"/,
        '626 code: an invalid byte beside valid Chinese never loses the valid text or raises an error' )
      or diag "answered " . ( $response ? $response->[0] : 'none' );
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
    my ( $response, $body, $error ) = $code_page->( $id, $code );
    ok( $response && $response->[0] == 200
          && $body =~ /class="runtime-error">[^<]*\Q$want\E/
          && index( $body, 'ok626' ) >= 0
          && $body !~ /class="runtime-error">[^<]*ok626/
          && $body !~ /Wide character/ && !$leaks->($body),
        "626 code: $label exact in errors, no Wide or module line" )
      or diag $response ? "answered $response->[0]; exact " . ( index( $body, $want ) >= 0 ? 1 : 0 )
      . '; wide ' . ( $body =~ /Wide character/ ? 1 : 0 ) : 'died: ' . substr( $error // '', 0, 160 );
}
{
    my ( $response, $body ) = $code_page->( 'warn626',
        q{CODE0: print 'W' . '626=' . "\x{4e2d}\x{6587}" . '=END626'; warn 'USER'.'626-warning' . chr(10);} );
    ok( $response && $response->[0] == 200 && index( $body, "W626=$zh=END626" ) >= 0 && index( $body, 'USER626-warning' ) >= 0
          && $body !~ /Wide character/,
        '626 code: a genuine user warning still shows beside Chinese output, only the Wide line is disciplined' )
      or diag "answered " . ( $response ? $response->[0] : 'none' )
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
    my ( $status, $bytes, $error, $ctype ) = $run->();
    my $want_bytes = defined $want ? encode( 'UTF-8', $want )
      : "RAW626=\xe4\xb8\xad\xe6\x96\x87\xff=END626";
    ok( defined $status && $status == 200 && ( $error // '' ) eq ''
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
    my ( $status, $bytes, $error, $ctype ) = $run->();
    ok( defined $status && $status == 200 && ( $error // '' ) eq ''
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
    my ( $response, $body ) = $code_page->( $id, $code );
    ok( $response && $response->[0] == 200
          && index( $body, 'Wide character is my own text 626' ) >= 0,
        "626 code: $label exact, discipline never deletes user text" )
      or diag "answered " . ( $response ? $response->[0] : 'none' );
}
{
    # Split per Amara's fault and Ryan 19 Dec 2026, ticket 626
    # comment 7868255822. Gating half, inside grounds 2-8: a real
    # die beside Chinese still shows its own message and warning
    # discipline adds no Wide line. Unruled half: stdout kept or
    # discarded on die is outside 626; stdout is not a separate
    # gate, so that demand alone is TODO. TODO-pass must be
    # reported, never silent.
    my ( $response, $body ) = $code_page->( 'die626',
        q{CODE0: print 'D' . '626=' . "\x{4e2d}\x{6587}" . '=END626'; die 'USERDIE626' . chr(10);} );
    ok( $response && index( $body, 'USERDIE626' ) >= 0
          && $body !~ /Wide character in/,
        '626 code: a real die beside Chinese still shows its message, no Wide line' )
      or diag "answered " . ( $response ? $response->[0] : 'none' )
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
    my ( $status, $bytes, $error, $ctype ) = $run->();
    ok( defined $status && $status == 200 && ( $error // '' ) eq ''
          && ( $ctype // '' ) =~ /charset=utf-8/i
          && $count->( $bytes, $want_bytes ) == 1
          && index( $bytes, encode( 'UTF-8', "\xe4\xb8\xad\xe6\x96\x87" ) ) < 0
          && $bytes !~ /Wide character in/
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
    my ( $status, $bytes, $error ) = $saved->( 'smix626.pl',
        q{print "SMIX626=\xe4\xb8\xad\xe6\x96\x87\xff=END626";} );
    ok( defined $status && $status == 200 && ( $error // '' ) eq ''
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

done_testing();

=head1 RESIDUALS

Named, not pinned: a real socket (file syswrite is the same Perl
death), browser rendering, child chunk-boundary splits, user
$SIG{__WARN__} and warnings FATAL, Latin-1 handler source on disk,
transient tied faces seek/binmode/syswrite (refusal words unruled),
streamed stderr shape, and the exact spelling of an invalid
capture byte. Windows child is binmoded where POSIX is not; proof
legs judge, skips named as skips. 657 owns params() in saved CODE,
so no cell here prints params from saved CODE.

=cut
