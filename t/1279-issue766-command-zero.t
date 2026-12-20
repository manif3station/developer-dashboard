# Issue 766 pins: a command named exactly 0, supported whole
# (Michael, 20 Dec 2026: in 6.59 before build 34, P2).
#
# Replication owed and done at pin time on master 7a67221382ba
# (Maya's investigation was text only): the reds below are that
# replication - dispatch and exec die Missing command name,
# hooks never run, spec/path/hook paths empty, which not found
# or usage, suggest and completion omit it, the WebSocket road
# refuses it unknown, top-level d2 0 falls to usage. Ordinary
# commands whole beside it: own road only, no blast radius.
#
# Census, every falsy command-identity seat by grep over lib/
# and bin/, each pinned by the road that reaches it, already
# length-judged, or out with evidence: SkillDispatcher dispatch,
# exec_command, execute_hooks, _execute_hooks_streaming (exec
# child), command_path, command_spec, command_hook_paths,
# _command_spec; CLI Skills _exec argv (shift or die, wider than
# the ticket); bin/d2 argv shift (shared with 748, pinned here
# for the custom road), dotted split and custom path already
# eq-judged; Which target shift, _locate_target, _builtin,
# _custom, _locate_skill_target, _command_hook_files,
# _custom_command_path; WebSocket command spec ternary, parse
# seats eq-judged; Suggest top-level and skill logical names,
# ranking eq-judged; Complete candidates ride Suggest, while
# its namespace and subcommand seats answer the Help catalog
# only - actions_for has no custom command, 0 and empty both
# answer no actions, so no observable context is lost there
# (out with that evidence, candidates at index 1 pinned).
# Help, CommandRunner, CollectorRunner, ProcessSupervision,
# InternalCLI, Web App and SkillManager _cli_command_details
# (eq-sound, metadata list works today) command seats already
# defined-and-
# eq judged. Files/Paths/Ticket names are not command identity.
# 661 re-verified: reserved shapes are dd, __init__ and .d and
# the Windows reserved set; 0 is in none of them. 748 skill
# identity and 750 static file not absorbed; skill 0 plus
# command 0 composed at the second gate. Nested foo.0 proven
# below, not assumed. Empty, absent and undef loud exact;
# traversal unweakened. Markers delimited, never substrings.

use strict;
use warnings;

use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Test::More tests => 19;

use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::CLI::Complete;
use Developer::Dashboard::CLI::Suggest;
use Developer::Dashboard::CLI::Which;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SkillDispatcher;
use Developer::Dashboard::WebSocket;

my $home = tempdir( CLEANUP => 1 );
local $ENV{HOME} = $home;
delete local $ENV{$_}
  for qw(DEVELOPER_DASHBOARD_RUNTIME_LAYERS DEVELOPER_DASHBOARD_BOOKMARKS);
chdir $home or die "Unable to chdir to $home: $!";

my $paths      = Developer::Dashboard::PathRegistry->new( home => $home );
my $dispatcher = Developer::Dashboard::SkillDispatcher->new( paths => $paths );

sub _write {
    my ( $path, $content, $mode ) = @_;
    make_path( ( File::Spec->splitpath($path) )[1] );
    open my $fh, '>:raw', $path or die "seed $path: $!";
    print {$fh} $content;
    close $fh or die "seed $path: $!";
    chmod $mode, $path if $mode;
    return $path;
}
sub _cmd { my ( $path, $marker ) = @_; _write( $path, "#!/usr/bin/env perl\nprint '[$marker]'; print \" \$_\" for \@ARGV; print \"\\n\";\n", 0755 ) }

my $skill = File::Spec->catdir( $paths->skills_root, 'plain766' );
_write( "$skill/config/config.json", "{\"skill_name\":\"plain766\"}\n" );
_cmd( "$skill/cli/hello766", 'HELLO766' );
_cmd( "$skill/cli/hello766.d/10-hook", 'HHOOK766' );
_cmd( "$skill/cli/0", 'ZERO766' );
_cmd( "$skill/cli/0.d/10-hook", 'ZHOOK766' );
_cmd( "$skill/skills/foo766/cli/0", 'NESTED766' );
_cmd( "$skill/skills/foo766/cli/bar766", 'FOOBAR766' );
my ($cli_root) = $paths->cli_roots;
_cmd( "$cli_root/top766", 'TOP766' );
_cmd( "$cli_root/top766.d/10-hook", 'TOPHOOK766' );
_cmd( "$cli_root/0", 'TOPZERO766' );
_cmd( "$cli_root/0.d/10-hook", 'TOPZHOOK766' );

my $suggest = Developer::Dashboard::CLI::Suggest->new( paths => $paths );

sub _which {
    my ($target) = @_;
    my $file = "$home/which766.out";
    unlink $file;
    my $err = '';
    {
        local *STDOUT;
        open STDOUT, '>', $file or die $!;
        eval { Developer::Dashboard::CLI::Which::run_which_command(
            command => 'which', args => [$target] ); 1 } or $err = $@;
    }
    my $out = '';
    if ( open my $fh, '<', $file ) { local $/; $out = <$fh> // ''; close $fh }
    return ( $out, $err );
}

# Premise: ordinary roads whole.
{
    my $d = $dispatcher->dispatch( 'plain766', 'hello766' );
    my ( $w, $we ) = _which('plain766.hello766');
    ok( ( $d->{stdout} // '' ) =~ /\[HHOOK766\].*\[HELLO766\]/s
          && $dispatcher->command_spec( 'plain766', 'hello766' )
          && ( grep { $_ eq 'plain766.hello766' } $suggest->skill_commands )
          && ( grep { $_ eq 'top766' } $suggest->top_level_candidates )
          && $w =~ /^COMMAND .*hello766$/m && $we eq '',
        '766 premise: ordinary command runs with hook, spec resolves, suggest and which name it, top custom listed' )
      or diag "dispatch=" . ( $d->{stdout} // $d->{error} // '?' ) . " which=$w $we cli=$cli_root";
}

# Dispatcher whole.
{
    my $d = $dispatcher->dispatch( 'plain766', '0' );
    ok( ( $d->{stdout} // '' ) =~ /\[ZHOOK766\].*\[ZERO766\]/s
          && ( $d->{exit_code} // -1 ) == 0,
        '766 dispatch: cli/0 runs and its cli/0.d hook actually runs first, own markers' )
      or diag "dispatch=" . ( $d->{stdout} // $d->{error} // '?' );
    my $hooks = $dispatcher->execute_hooks( 'plain766', '0' );
    my $spec  = $dispatcher->command_spec( 'plain766', '0' );
    ok( $hooks && %{ $hooks->{hooks} || {} }
          && $spec && ( $spec->{cmd_path} // '' ) =~ m{cli[/\\]0\z}
          && ( $spec->{command_name} // '' ) eq '0'
          && ( $dispatcher->command_path( 'plain766', '0' ) // '' ) =~ m{cli[/\\]0\z}
          && $dispatcher->command_hook_paths( 'plain766', '0' ) == 1,
        '766 resolve: hooks, spec with command_name 0, path and hook paths all resolve the real file' )
      or diag "hooks=" . scalar( keys %{ $hooks->{hooks} || {} } ) . " spec=" . ( $spec ? $spec->{cmd_path} : 'undef' );
    my $nested = $dispatcher->dispatch( 'plain766', 'foo766.0' );
    my $ctl    = $dispatcher->dispatch( 'plain766', 'foo766.bar766' );
    ok( ( $ctl->{stdout} // '' ) =~ /\[FOOBAR766\]/
          && ( $nested->{stdout} // '' ) =~ /\[NESTED766\]/,
        '766 nested: foo766.0 proven by pin beside foo766.bar766, never assumed' )
      or diag "nested=" . ( $nested->{stdout} // $nested->{error} // '?' ) . " ctl=" . ( $ctl->{stdout} // $ctl->{error} // '?' );
}

# exec in a child, dispatcher and CLI _exec argv.
{
    my $script = _write( "$home/exec766.pl", <<'CHILD' );
use strict; use warnings;
my ( $lib, $mode, $command ) = @ARGV;
unshift @INC, $lib;
if ( $mode eq 'cli' ) {
    require Developer::Dashboard::CLI::Skills;
    exit Developer::Dashboard::CLI::Skills::run_skills_command(
        command => 'skills', args => [ '_exec', 'plain766', $command ] );
}
require Developer::Dashboard::PathRegistry;
require Developer::Dashboard::SkillDispatcher;
my $d = Developer::Dashboard::SkillDispatcher->new(
    paths => Developer::Dashboard::PathRegistry->new( home => $ENV{HOME} ) );
my $r = $d->exec_command( 'plain766', $command );
print 'ERROR:', $r->{error} // 'returned';
exit 3;
CHILD
    my $run = sub { my ( $m, $c ) = @_;
        my $out = qx{"$^X" "$script" "$Bin/../lib" $m $c 2>&1}; return ( $? >> 8, $out // '' ) };
    my ( $crc, $ctl ) = $run->( 'api', 'hello766' );
    my ( $rc, $out )  = $run->( 'api', '0' );
    my ( $xrc, $x )   = $run->( 'cli', '0' );
    ok( $crc == 0 && $ctl =~ /\[HHOOK766\].*\[HELLO766\]/s,
        '766 exec premise: ordinary command execs in a child with its streaming hook first' ) or diag "rc=$crc $ctl";
    ok( $rc == 0 && $out =~ /\[ZHOOK766\].*\[ZERO766\]/s
          && $xrc == 0 && $x =~ /\[ZHOOK766\].*\[ZERO766\]/s,
        '766 exec: command 0 execs through dispatcher and CLI _exec argv alike, streaming hooks road included' )
      or diag "api rc=$rc $out; cli rc=$xrc $x";
}

# Real bin/d2: dotted and top-level custom.
{
    my $d2 = "$Bin/../bin/d2";
    my $run = sub { my (@a) = @_; my $o = qx{"$^X" "$d2" @a 2>&1}; return ( $? >> 8, $o // '' ) };
    my ( $crc, $ctl ) = $run->('plain766.hello766');
    my ( $trc, $top ) = $run->('top766');
    ok( $crc == 0 && index( $ctl, '[HELLO766]' ) >= 0 && $trc == 0 && $top =~ /\[TOPHOOK766\].*\[TOP766\]/s,
        '766 cli premise: dotted ordinary and top custom with its hook run through the real switchboard' )
      or diag "dotted rc=$crc $ctl; top rc=$trc $top";
    my ( $rc, $out ) = $run->('plain766.0');
    my ( $zrc, $z )  = $run->('0');
    ok( $rc == 0 && $out =~ /\[ZHOOK766\].*\[ZERO766\]/s,
        '766 cli: d2 plain766.0 runs cli/0 with its streaming hook first, never Missing' ) or diag "rc=$rc $out";
    ok( $zrc == 0 && $z =~ /\[TOPZHOOK766\].*\[TOPZERO766\]/s,
        '766 cli: d2 0 runs the top-level custom command 0 with its hook first, never usage' ) or diag "rc=$zrc " . substr( $z, 0, 120 );
    my ( $arc, $args ) = $run->( 'plain766.0', 'ARG766' );
    my ( $brc, $bargs ) = $run->( '0', 'TOPARG766' );
    ok( $arc == 0 && index( $args, '[ZERO766] ARG766' ) >= 0
          && $brc == 0 && index( $bargs, '[TOPZERO766] TOPARG766' ) >= 0,
        '766 cli: an argument survives the shift fixes on dotted and top command 0 alike' )
      or diag "dotted rc=$arc $args; top rc=$brc " . substr( $bargs, 0, 120 );
}

# Which, suggest, completion.
{
    my ( $w, $we ) = _which('plain766.0');
    my ( $t, $te ) = _which('0');
    ok( $we eq '' && $w =~ m{^COMMAND .*cli[/\\]0$}m && $w =~ /^HOOK /m,
        '766 which: plain766.0 resolves command and hook files' ) or diag "out=$w err=$we";
    ok( $te eq '' && $t =~ m{^COMMAND .*[/\\]0$}m && $t =~ m{^HOOK .*0\.d[/\\]10-hook$}m,
        '766 which: which 0 resolves the top custom command and its HOOK line, never usage' ) or diag "out=$t err=$te";
    ok( ( grep { $_ eq 'plain766.0' } $suggest->skill_commands )
          && ( grep { $_ eq '0' } $suggest->top_level_candidates ),
        '766 suggest: skill list names plain766.0 and top-level candidates name 0' )
      or diag "skills=" . join( ',', $suggest->skill_commands );
    my @complete = Developer::Dashboard::CLI::Complete::complete(
        words => [ 'd2', '' ], index => 1 );
    my @zero = Developer::Dashboard::CLI::Complete::complete(
        words => [ 'd2', '0' ], index => 1 );
    ok( ( grep { $_ eq '0' } @complete )
          && ( grep { $_ eq 'plain766.0' } @complete )
          && ( grep { $_ eq '0' } @zero ),
        '766 complete: completion candidates name 0 and plain766.0, and typing 0 keeps it' )
      or diag "complete has zero=" . scalar( grep { $_ eq '0' } @complete );
    my $near = $suggest->unknown_command_message('00');
    ok( $near =~ /^  d2 0$/m,
        '766 suggest: a near miss names d2 0 among the suggestions' ) or diag "near=$near";
}

# WebSocket command road, real producer.
{
    my $produce = sub {
        my ($command) = @_;
        my ( $producer, $refusal ) = Developer::Dashboard::WebSocket::_new_command_producer(
            { windows => ( $^O eq 'MSWin32' ? 1 : 0 ), paths => $paths },
            { command => $command, form => 'cmd', name => $command, identity => "cmd:$command" },
            $dispatcher );
        return ( undef, $refusal // 'refused' ) if !$producer;
        my $out = '';
        for ( 1 .. 100 ) {
            if ( open my $fh, '<', $producer->{file} ) { local $/; $out = <$fh> // ''; close $fh }
            last if $out =~ /\]/;
            select undef, undef, undef, 0.1;
        }
        kill 9, $producer->{pid} if $producer->{pid};
        unlink $producer->{file};
        return ( $out, '' );
    };
    my ( $ctl, $ce ) = $produce->('plain766.hello766');
    ok( defined $ctl && index( $ctl, '[HELLO766]' ) >= 0,
        '766 ws premise: ordinary command producer spawns and streams its marker' )
      or diag "ctl=" . ( $ctl // 'undef' ) . " err=$ce";
    my ( $out, $err ) = $produce->('plain766.0');
    ok( defined $out && index( $out, '[ZERO766]' ) >= 0,
        '766 ws: ws command plain766.0 spawns cli/0, never refused unknown' )
      or diag "out=" . ( $out // 'undef' ) . " err=$err";
    my ( $missing, $me ) = $produce->('plain766.missing766');
    ok( !defined $missing && $me =~ /unknown command/,
        '766 ws control: an absent command stays refused unknown in words' ) or diag "err=$me";
}

# Empty, undef, absent, traversal loud.
{
    my $empty   = $dispatcher->dispatch( 'plain766', '' );
    my $undef   = $dispatcher->dispatch( 'plain766', undef );
    my $absent  = $dispatcher->dispatch( 'plain766', 'missing766' );
    my $trav    = $dispatcher->dispatch( 'plain766', '../cli/0' );
    my $trav2   = $dispatcher->dispatch( 'plain766', 'hello766/../../cli/0' );
    my ( $w, $we ) = _which('plain766.missing766');
    ok( ( $empty->{error} // '' ) eq 'Missing command name'
          && ( $undef->{error} // '' ) eq 'Missing command name'
          && ( $absent->{error} // '' ) ne ''
          && ( $trav->{error} // '' ) =~ /not found/
          && ( $trav2->{error} // '' ) =~ /not found/
          && index( $trav->{stdout} // '', '[ZERO766]' ) < 0
          && index( $trav2->{stdout} // '', '[ZERO766]' ) < 0
          && $we =~ /not found/,
        '766 refusals: empty and undef Missing exact, absent and slash traversal refused not found with no marker, which absent not found' )
      or diag "absent=" . ( $absent->{error} // '?' ) . " trav=" . ( $trav->{error} // $trav->{stdout} // '?' ) . " which=$we";
}


__END__

=pod

=head1 NAME

t/1279-issue766-command-zero.t - a command named exactly 0

=head1 PURPOSE

Pins issue 766: command 0 runs with hooks on dispatch, exec,
CLI and WebSocket roads and is named by which, suggest and
completion, with ordinary and refusal controls whole.

=head1 WHY IT EXISTS

Command 0 was falsy at every identity seat, so a lawful command
silently never ran, was never named and was refused unknown.

=head1 WHEN TO USE

When changing command dispatch, exec, CLI switchboard, which,
suggest, completion or the WebSocket command road.

=head1 HOW TO USE

Run it with prove as below; reds name the identity seat left
truth-judged, controls prove ordinary and refusal roads whole.

=head1 WHAT USES IT

The 766 gate and the whole suite; no product code reads it.

=head1 EXAMPLES

    prove -b t/1279-issue766-command-zero.t

=head1 RUN RECORD

20 Dec 2026, master 7a67221382ba: replication and pins; reds
exactly the falsy command identity, controls green. Windows
and Mac unrun locally, never passes.

=cut
