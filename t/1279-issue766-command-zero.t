#!/usr/bin/env perl

use strict;
use warnings;

use Capture::Tiny qw(capture);
use Cwd qw(abs_path);
use Encode qw(decode_utf8 encode_utf8);
use JSON::XS qw(decode_json encode_json);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Time::HiRes qw(sleep);
use lib "$Bin/../lib";

use Developer::Dashboard::CLI::Complete;
use Developer::Dashboard::CLI::Skills;
use Developer::Dashboard::CLI::Suggest;
use Developer::Dashboard::CLI::Which;
use Developer::Dashboard::InternalCLI;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SkillDispatcher;
use Developer::Dashboard::SkillManager;
use Developer::Dashboard::WebSocket;
use Test::More;

my $repo_root = abs_path( File::Spec->catdir( $Bin, '..' ) );
my $bin       = File::Spec->catfile( $repo_root, 'bin', 'd2' );
my $home      = tempdir( CLEANUP => 1 );
my $state     = tempdir( CLEANUP => 1 );
my $inherited_runtime = tempdir( CLEANUP => 1 );
local $ENV{HOME}                           = $home;
local $ENV{DEVELOPER_DASHBOARD_STATE_ROOT} = $state;
local $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS} = $inherited_runtime;
delete $ENV{DEVELOPER_DASHBOARD_MAIN_GATE};
chdir $home or die "Unable to chdir to $home: $!";

my $inherited_command = write_runnable(
    File::Spec->catfile( $inherited_runtime, 'cli', 'inherited-only' ),
    q{print "inherited-runtime-marker\n";},
);
delete $ENV{DEVELOPER_DASHBOARD_RUNTIME_LAYERS};

my $paths    = Developer::Dashboard::PathRegistry->new( home => $home );
my $manager  = Developer::Dashboard::SkillManager->new( paths => $paths );
my $dispatch = Developer::Dashboard::SkillDispatcher->new( paths => $paths );
my $skill    = $paths->skill_root('zero-skill');
my $nested   = $paths->skill_root('foo');
my $cli_root = ( $paths->cli_roots )[-1];
is( $cli_root, File::Spec->catdir( $home, '.developer-dashboard', 'cli' ),
    'test fixture selects the temporary-home CLI root, not an inherited runtime layer' );

my ( $inherited_which_stdout, $inherited_which_stderr, $inherited_which_exit ) = capture {
    system( $^X, '-I', File::Spec->catdir( $repo_root, 'lib' ), $bin, 'which', 'inherited-only' );
};
isnt( $inherited_which_exit >> 8, 0, 'child d2 process does not discover commands from an inherited runtime layer' );
unlike( $inherited_which_stdout . $inherited_which_stderr, qr/\Q$inherited_command\E|inherited-runtime-marker/,
    'child d2 process cannot resolve the inherited runtime command' );

# write_runnable($path, $body)
# Creates one executable Perl fixture at the requested path, making its parent
# directories first and checking every file operation.
# Input: absolute fixture path and Perl body text.
# Output: the created fixture path.
sub write_runnable {
    my ( $path, $body ) = @_;
    my ( undef, $directory ) = File::Spec->splitpath($path);
    make_path($directory) if !-d $directory;
    open my $fh, '>', $path or die "Unable to write $path: $!";
    print {$fh} "#!$^X\nuse strict;\nuse warnings;\n", $body;
    close $fh or die "Unable to close $path: $!";
    chmod 0755, $path or die "Unable to chmod $path: $!";
    return $path;
}

{
    package Issue766::FailingDispatcher;
    our @ISA = ('Developer::Dashboard::SkillDispatcher');
    sub execute_hooks { die "hook worker fixture failure\n" }
}

{
    package Issue766::SlowDispatcher;
    our @ISA = ('Developer::Dashboard::SkillDispatcher');
    sub execute_hooks {
        sleep 1.5;
        return { hooks => {}, result_state => {} };
    }
}

{
    package Issue766::ShortSlowDispatcher;
    our @ISA = ('Developer::Dashboard::SkillDispatcher');
    sub execute_hooks {
        sleep 0.5;
        return { hooks => {}, result_state => {} };
    }
}

{
    package Issue766::EnvironmentDispatcher;
    our @ISA = ('Developer::Dashboard::SkillDispatcher');
    sub execute_hooks {
        my $value = defined $ENV{ISSUE766_HOOK_INPUT} ? $ENV{ISSUE766_HOOK_INPUT} : '<missing>';
        return {
            hooks => { 'env-hook.pl' => { stdout => "hook-env:$value\n", stderr => '' } },
            hook_order => ['env-hook.pl'], result_state => {},
        };
    }
}

my $skill_command = write_runnable(
    File::Spec->catfile( $skill, 'cli', '0' ),
    q{print "skill-zero:@ARGV\n";},
);
my $skill_hook = write_runnable(
    File::Spec->catfile( $skill, 'cli', '0.d', '00-marker.pl' ),
    q{print "skill-hook-zero\n";},
);
my $numeric_skill = $paths->skill_root('0');
my $numeric_skill_command = write_runnable(
    File::Spec->catfile( $numeric_skill, 'cli', '0' ),
    q{print "numeric-skill-command-zero:@ARGV\n";},
);
write_runnable(
    File::Spec->catfile( $numeric_skill, 'cli', '0.d', '00-numeric-skill-marker.pl' ),
    q{print "numeric-skill-hook-zero\n";},
);
my $project_hook = write_runnable(
    File::Spec->catfile( $home, 'project', '.developer-dashboard', 'skills', 'zero-skill', 'cli', '0.d', '00-marker.pl' ),
    q{print "project-hook-zero\n";},
);
my $nested_project_hook = write_runnable(
    File::Spec->catfile( $home, 'project', 'nested', '.developer-dashboard', 'skills', 'zero-skill', 'cli', '0.d', '00-marker.pl' ),
    q{print "nested-project-hook-zero\n";},
);
my $nested_command = write_runnable(
    File::Spec->catfile( $nested, 'skills', 'bar', 'cli', '0' ),
    q{print "nested-zero:@ARGV\n";},
);
my $top_command = write_runnable(
    File::Spec->catfile( $cli_root, '0' ),
    q{print "top-zero:@ARGV\n";},
);
my $top_hook = write_runnable(
    File::Spec->catfile( $cli_root, '0.d', '00-marker.pl' ),
    q{print "top-hook-zero\n";},
);
my $outside_command = write_runnable(
    File::Spec->catfile( $home, '.developer-dashboard', 'outside-command' ),
    q{print "outside-command-marker\n";},
);
write_runnable(
    File::Spec->catfile( $home, '.developer-dashboard', 'outside-command.d', '00-marker.pl' ),
    q{print "outside-hook-marker\n";},
);
my $ordinary_top = write_runnable(
    File::Spec->catfile( $cli_root, 'ordinary-top' ),
    q{print "ordinary-top:@ARGV\n";},
);
my $ordinary_command = write_runnable(
    File::Spec->catfile( $skill, 'cli', 'ordinary' ),
    q{print "ordinary-command:@ARGV\n";},
);
my $input_echo_command = write_runnable(
    File::Spec->catfile( $skill, 'cli', 'input-echo' ),
    q{my $line = <STDIN>; print "received:$line" if defined $line;},
);
my $ordinary_hook = write_runnable(
    File::Spec->catfile( $skill, 'cli', 'ordinary.d', '00-marker.pl' ),
    q{print "ordinary-skill-hook\n";},
);
my $skill_init = write_runnable(
    File::Spec->catfile( $skill, 'cli', '__init__' ),
    q{print "skill-init-control\n";},
);

# Whole command-identity census (fixed/unreachable/out, per issue 766):
# Fixed: SkillDispatcher dispatch, exec_command, execute_hooks,
# _execute_hooks_streaming, command_path, command_spec, command_hook_paths and
# _command_spec; Skills::_skills_action_exec; Which's run_which target shift,
# _locate_target, _custom_target, _custom_command_path and
# _command_hook_files; Suggest top-level and skill enumeration; Complete's
# command-0 and help-target completion namespaces; WebSocket's command
# producer, preflight and hook road. Public d2
# checks both the command and per-command hook roots before a path join. Tests
# directly cover the hook executors and Which hook-file lookup; their parent
# public roads exercise the other internal seats.
# Out: Which::_locate_skill_target handles only dotted skill targets, so the
# top-level token 0 falls through to _custom_target. Which::_builtin_target
# has no 0 mapping, proven by InternalCLI::canonical_helper_name('0') below.
# Other built-in help and helper maps resolve named built-ins, not custom
# command identities. GREEN controls: bin/d2 argv extraction is defined-aware;
# dotted command splitting uses exact empty checks; public d2 0 and
# d2 zero-skill.0 are exercised below.
# WebSocket syntax parsing rejects only empty and accepts the dotted 0 token.
# SkillManager::_cli_command_details retains 0, proven through public usage JSON.
# AC2's command `list` seat is the `cli` inventory in `d2 skills usage ... -o
# json`; `d2 skills list` enumerates installed skills, not their commands.
# Nested foo.bar.0 is proven separately. Private CLI hooks are the `cli/0.d`
# marker and both hook executors are directly pinned. The private built-in
# helper directory is `cli/dd`, not the public `dd` command; the bare-skill
# `cli/__init__` fallback is a separate route; `.d` is a suffix on a named
# command's hook-directory (`cli/0.d`), not evidence about standalone `.d`.
# Tests below pin those exact shapes without treating them as command 0.
# WebSocket hook parity is explicit in AC1. The command-0 hook and an ordinary
# command hook are both pinned, so an implementation cannot special-case 0.
# Issue 661 reserved-name protection is for file/page identifiers: its
# t/1211-issue661-filename-nfc-reserved.t covers CON, COM/LPT forms,
# trailing-dot/space and other saved page identifiers, not CLI command tokens.
# The generic command path segment validator admits 0. Ordinary command,
# private-dd, __init__, the proven `cli/0.d` hook suffix and exact
# empty/undefined controls remain green. Standalone `.d` is not pinned.
# Public top-level traversal is pinned because AC3 and Requirement 5 explicitly
# preserve traversal controls. A command beside the public cli root and its
# matching hook directory must not be reached through `d2 ../outside-command`
# or `d2 which`.

my $spec = $dispatch->command_spec( 'zero-skill', '0' );
ok( $spec && $spec->{cmd_path} eq $skill_command, 'command_spec resolves the real cli/0 file' );
is( $dispatch->command_path( 'zero-skill', '0' ), $skill_command, 'command_path returns the real cli/0 file' );
is_deeply( [ $dispatch->command_hook_paths( 'zero-skill', '0' ) ], [ $skill_hook ], 'hook path lookup finds cli/0.d' );

my $skill_result = $dispatch->dispatch( 'zero-skill', '0', 'arg' );
ok( !$skill_result->{error}, 'dispatch accepts command name 0' ) or diag $skill_result->{error};
like( $skill_result->{stdout} // '', qr/^skill-hook-zero$/m, 'dispatch runs the command-0 hook marker' );
like( $skill_result->{stdout} // '', qr/^skill-zero:arg$/m, 'dispatch runs command 0 with its argument marker' );
ok( exists $skill_result->{hooks}{'00-marker.pl'}, 'dispatch reports the command-0 hook result' );
my $numeric_skill_spec = $dispatch->command_spec( '0', '0' );
ok( $numeric_skill_spec && $numeric_skill_spec->{cmd_path} eq $numeric_skill_command,
    'the composed skill-0 command-0 identity resolves its own file' );
my $numeric_skill_result = $dispatch->dispatch( '0', '0', 'composed-arg' );
ok( !$numeric_skill_result->{error}, 'the composed skill-0 command-0 identity dispatches' )
  or diag $numeric_skill_result->{error};
like( $numeric_skill_result->{stdout} // '', qr/^numeric-skill-hook-zero$/m,
    'the composed identity runs the hook under skill 0' );
like( $numeric_skill_result->{stdout} // '', qr/^numeric-skill-command-zero:composed-arg$/m,
    'the composed identity runs command 0 under skill 0 with its argument' );
my $home_runtime_root = File::Spec->catdir( $home, '.developer-dashboard' );
make_path($home_runtime_root) if !-d $home_runtime_root;
my $runtime_env_file = File::Spec->catfile( $home_runtime_root, '.env.pl' );
my $runtime_inc_marker = File::Spec->catdir( $home_runtime_root, 'runtime-inc-marker' );
open my $runtime_env_fh, '>', $runtime_env_file or die "Unable to write $runtime_env_file: $!";
print {$runtime_env_fh} 'push @INC, ' . "'$runtime_inc_marker';\n";
close $runtime_env_fh or die "Unable to close $runtime_env_file: $!";
my @inc_before_hooks = @INC;
my $direct_hooks = $dispatch->execute_hooks( 'zero-skill', '0' );
ok( exists $direct_hooks->{hooks}{'00-marker.pl'}, 'direct execute_hooks accepts command name 0' );
like( $direct_hooks->{hooks}{'00-marker.pl'}{stdout} // '', qr/^skill-hook-zero$/m,
    'direct execute_hooks runs the anchored command-0 hook marker' );
is_deeply( \@INC, \@inc_before_hooks, 'hook environment loading does not leak runtime paths into the dispatcher @INC' );
unlink $runtime_env_file or die "Unable to remove $runtime_env_file: $!";
my $stream_hooks = $dispatch->_execute_hooks_streaming( 'zero-skill', '0', [$skill] );
ok( exists $stream_hooks->{hooks}{'00-marker.pl'}, 'direct streaming-hook road accepts command name 0' );
like( $stream_hooks->{hooks}{'00-marker.pl'}{stdout} // '', qr/^skill-hook-zero$/m,
    'direct streaming-hook road runs the anchored command-0 marker' );

chdir File::Spec->catdir( $home, 'project', 'nested' )
  or die "Unable to enter layered hook fixture: $!";
my $duplicate_hooks = $dispatch->execute_hooks( 'zero-skill', '0' );
is( scalar keys %{ $duplicate_hooks->{hooks} }, 3,
    'three same-named command hooks retain separate result entries across layers' );
my $duplicate_hook_log = File::Temp->new( UNLINK => 1, SUFFIX => '.wslog' );
my $duplicate_hook_log_path = $duplicate_hook_log->filename;
close $duplicate_hook_log or die "Unable to close $duplicate_hook_log_path: $!";
ok( Developer::Dashboard::WebSocket::_write_command_hook_output(
        $duplicate_hook_log_path, $duplicate_hooks ),
    'WebSocket can record output from duplicate hook basenames' );
open my $duplicate_hook_fh, '<:raw', $duplicate_hook_log_path
  or die "Unable to read $duplicate_hook_log_path: $!";
my $duplicate_hook_output = do { local $/; <$duplicate_hook_fh> // '' };
close $duplicate_hook_fh or die "Unable to close $duplicate_hook_log_path: $!";
is( $duplicate_hook_output,
    "skill-hook-zero\nproject-hook-zero\nnested-project-hook-zero\n",
    'WebSocket preserves every same-named hook result in layer order' );
my $duplicate_spec = $dispatch->command_spec( 'zero-skill', '0' );
my $duplicate_stream_hooks = $dispatch->_execute_hooks_streaming(
    'zero-skill', '0', $duplicate_spec->{skill_layers} );
is( scalar keys %{ $duplicate_stream_hooks->{hooks} }, 3,
    'streaming hooks retain all same-named results across three layers' );
is_deeply(
    [ sort map { $_->{stdout} } values %{ $duplicate_stream_hooks->{hooks} } ],
    [ sort ( "skill-hook-zero\n", "project-hook-zero\n", "nested-project-hook-zero\n" ) ],
    'streaming hook results keep each layer output distinct',
);
my $nonzero_last_result_hook = write_runnable(
    File::Spec->catfile( $home, 'project', 'nested', '.developer-dashboard', 'skills', 'zero-skill', 'cli', '0.d', '99-nonzero.pl' ),
    q{print "nonzero-hook\n"; exit 7;},
);
my $nonzero_hook_result = $dispatch->execute_hooks( 'zero-skill', '0' );
is( $nonzero_hook_result->{last_result}{exit}, 7,
    'execute_hooks exposes the final hook exit code instead of the raw wait status' );
my $nonzero_stream_result = $dispatch->_execute_hooks_streaming(
    'zero-skill', '0', $duplicate_spec->{skill_layers} );
is( $nonzero_stream_result->{last_result}{exit}, 7,
    'streaming hooks expose the final hook exit code instead of the raw wait status' );
unlink $nonzero_last_result_hook or die "Unable to remove $nonzero_last_result_hook: $!";
chdir $home or die "Unable to restore test working directory: $!";

my $ordinary_result = $dispatch->dispatch( 'zero-skill', 'ordinary', 'control-arg' );
ok( !$ordinary_result->{error}, 'ordinary command control still dispatches' ) or diag $ordinary_result->{error};
like( $ordinary_result->{stdout} // '', qr/^ordinary-command:control-arg$/m, 'ordinary command control retains its arguments' );

is( scalar(Developer::Dashboard::PathRegistry::validated_path_segments('0')), 1,
    'the general path-segment validator accepts literal command name 0' );
my $private_skills_helper = Developer::Dashboard::InternalCLI::helper_path( paths => $paths, name => 'skills' );
like( $private_skills_helper, qr{[\\/]cli[\\/]dd[\\/]skills\z}, 'built-in skills helper stays under the private cli/dd namespace' );
is( Developer::Dashboard::InternalCLI::canonical_helper_name('dd'), '', 'dd namespace is not a public built-in command name' );
is( Developer::Dashboard::InternalCLI::canonical_helper_name('0'), '', 'command 0 is not a built-in helper mapping' );

my ( $bare_skill_stdout, $bare_skill_stderr, $bare_skill_exit ) = capture {
    system( $^X, '-I', File::Spec->catdir( $repo_root, 'lib' ), $bin, 'zero-skill' );
};
is( $bare_skill_exit >> 8, 0, 'bare skill command still reaches its __init__ self-script control' );
like( $bare_skill_stdout, qr/^skill-init-control$/m, 'bare skill command runs the anchored __init__ marker' );

my $nested_spec = $dispatch->command_spec( 'foo', 'bar.0' );
ok( $nested_spec && $nested_spec->{cmd_path} eq $nested_command, 'nested foo.bar.0 command resolves by its command tail' );
my $nested_result = $dispatch->dispatch( 'foo', 'bar.0', 'nested-arg' );
ok( !$nested_result->{error}, 'nested command tail 0 dispatches' ) or diag $nested_result->{error};
like( $nested_result->{stdout} // '', qr/^nested-zero:nested-arg$/m, 'nested command 0 receives its anchored argument marker' );

my $suggest = Developer::Dashboard::CLI::Suggest->new( paths => $paths, manager => $manager );
ok( scalar( grep { $_ eq '0' } $suggest->top_level_candidates ), 'top-level candidate enumeration includes 0' );
ok( scalar( grep { $_ eq 'zero-skill.0' } $suggest->skill_commands('zero-skill') ), 'skill command enumeration includes zero-skill.0' );
ok( scalar( grep { $_ eq 'foo.bar.0' } $suggest->skill_commands('foo') ), 'nested command enumeration includes foo.bar.0' );
like( $suggest->unknown_command_message('00'), qr/^  d2 0$/m, 'top-level suggestion names command 0' );
like( $suggest->unknown_skill_command_message( 'zero-skill', '00' ), qr/^  d2 zero-skill\.0$/m, 'skill suggestion names command 0' );

my @completion = Developer::Dashboard::CLI::Complete::complete(
    words => [ 'd2', '0' ],
    index => 1,
);
ok( scalar( grep { $_ eq '0' } @completion ), 'top-level completion includes command 0' );

my @completion_namespace;
{
    local *Developer::Dashboard::CLI::Help::actions_for = sub {
        push @completion_namespace, $_[0];
        return $_[0];
    };
    Developer::Dashboard::CLI::Complete::complete(
        words => [ 'd2', '0', '' ],
        index => 2,
    );
}
is_deeply( \@completion_namespace, ['0'], 'second-word completion keeps literal 0 as its command namespace' );

my @help_completion_namespace;
my @help_zero_completion;
{
    local *Developer::Dashboard::CLI::Help::actions_for = sub {
        push @help_completion_namespace, $_[0];
        return $_[0] eq '0' ? ('0') : ();
    };
    @help_zero_completion = Developer::Dashboard::CLI::Complete::complete(
        words => [ 'd2', 'help', '0', '' ],
        index => 3,
    );
}
is_deeply( \@help_completion_namespace, ['0'], 'help-target completion keeps literal 0 as its command namespace' );
is_deeply( \@help_zero_completion, ['0'], 'help-target completion returns the command-0 namespace action' );

my ( $parsed_zero, $parse_error ) = Developer::Dashboard::WebSocket::_parse_subscription('ws:cmd@zero-skill.0?arg');
is( $parse_error, undef, 'WebSocket parses command-0 subscription syntax' );
my $unicode_named_path = File::Spec->catdir( $state, encode_utf8("named-\x{e9}") );
make_path($unicode_named_path);
my $payload_named_paths = { issue766_payload_probe => $unicode_named_path };
my $payload_paths = Developer::Dashboard::PathRegistry->new(
    home => $home,
    workspace_roots => [$home],
    project_roots => [],
    named_paths => $payload_named_paths,
);
my $payload_dispatch = Developer::Dashboard::SkillDispatcher->new( paths => $payload_paths );
my $captured_spawn_argv;
my $captured_spawn_options;
my $captured_hook_producer;
my $captured_hook_error;
{
    local *Developer::Dashboard::WebSocket::spawn = sub {
        $captured_spawn_argv = $_[0];
        $captured_spawn_options = $_[1];
        return 2147483647;
    };
    ( $captured_hook_producer, $captured_hook_error ) = Developer::Dashboard::WebSocket::_new_command_producer(
        {
            paths => $payload_paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ),
            command_environment => { ISSUE766_ARGV_SECRET => 'do-not-expose-in-argv' },
        },
        $parsed_zero,
        $payload_dispatch,
    );
}
my ($runner_arg_index) = ref $captured_spawn_argv eq 'ARRAY'
  ? grep { $captured_spawn_argv->[$_] eq '-e' } 0 .. $#$captured_spawn_argv
  : ();
ok( defined $runner_arg_index, 'hook worker launch captures an explicit Perl runner payload' )
  or diag $captured_hook_error;
my $captured_runner_source = defined $runner_arg_index
  ? $captured_spawn_argv->[ $runner_arg_index + 1 ] : '';
unlike( $captured_runner_source, qr/\buse Developer::Dashboard::WebSocket\b/,
    'hook worker runner does not compile the full WebSocket server module' );
my $captured_request_path = defined $runner_arg_index
  ? $captured_spawn_argv->[ $runner_arg_index + 2 ] : '';
ok( $captured_request_path && -f $captured_request_path,
    'hook worker receives its JSON request through a private file' );
SKIP: {
    skip 'POSIX mode bits are not a Windows ACL assertion', 1 if $^O eq 'MSWin32';
    is( ( stat($captured_request_path) )[2] & 0777, 0600,
        'hook request file permissions are owner-only' );
}
unlike( join( "\0", @{$captured_spawn_argv} ), qr/do-not-expose-in-argv/,
    'hook worker argv does not expose the service environment snapshot' );
unlike( join( "\0", @{$captured_spawn_argv} ), qr/\{"paths"/,
    'hook worker argv does not carry the serialized request payload' );
is( $captured_spawn_options->{env}{ISSUE766_ARGV_SECRET}, 'do-not-expose-in-argv',
    'hook worker receives the service environment through spawn env' );
my $captured_request_text = '';
if ( $captured_request_path && open my $captured_request_fh, '<:raw', $captured_request_path ) {
    local $/;
    $captured_request_text = <$captured_request_fh> // '';
    close $captured_request_fh or die "Unable to close captured hook request: $!";
}
my $captured_hook_request = length($captured_request_text) ? decode_json($captured_request_text) : {};
is_deeply( $captured_hook_request->{paths}{workspace_roots}, [$home],
    'hook worker payload preserves non-empty workspace roots as an array' );
is_deeply( $captured_hook_request->{paths}{project_roots}, [],
    'hook worker payload preserves empty project roots as an array' );
is_deeply( $captured_hook_request->{paths}{named_paths},
    { issue766_payload_probe => decode_utf8($unicode_named_path) },
    'hook worker payload keeps UTF-8 named paths aligned after empty path arrays' );
Developer::Dashboard::WebSocket::_close_producer_files($captured_hook_producer)
  if $captured_hook_producer;
ok( !$captured_request_path || !-e $captured_request_path,
    'hook request file is removed during producer cleanup' );
my $large_request_args = join ' ', ('x') x 40_000;
my ( $large_request_parsed, $large_request_parse_error ) =
  Developer::Dashboard::WebSocket::_parse_subscription("ws:cmd\@zero-skill.0?$large_request_args");
my ( $large_request_producer, $large_request_error, $large_request_argv );
{
    local *Developer::Dashboard::WebSocket::spawn = sub {
        $large_request_argv = $_[0];
        return 2147483647;
    };
    ( $large_request_producer, $large_request_error ) = Developer::Dashboard::WebSocket::_new_command_producer(
        { paths => $payload_paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ) },
        $large_request_parsed,
        $payload_dispatch,
    ) if $large_request_parsed;
}
ok( $large_request_producer, 'large command arguments start with file-backed worker request' )
  or diag $large_request_parse_error || $large_request_error;
my $large_request_file = $large_request_producer ? $large_request_producer->{hook_request_file} : undef;
cmp_ok( -s $large_request_file, '>', 131_072,
    'large JSON worker payload exceeds the single-argument size while staying in its file' )
  if $large_request_file;
ok( $large_request_file && !scalar( grep { length($_) > 131_072 } @{$large_request_argv} ),
    'large JSON payload is not passed as a process argument' );
Developer::Dashboard::WebSocket::_close_producer_files($large_request_producer)
  if $large_request_producer;
my ( $oversized_request_producer, $oversized_request_error, @oversized_request_files );
my $oversized_request_parsed = { %{$parsed_zero}, args => 'x' x ( 8 * 1024 * 1024 + 1 ) };
{
    local $ENV{TMPDIR} = $state;
    my @before = glob( File::Spec->catfile( $state, '*' ) );
    {
        local *Developer::Dashboard::WebSocket::spawn = sub { die 'oversized request must be refused before spawn' };
        ( $oversized_request_producer, $oversized_request_error ) =
          Developer::Dashboard::WebSocket::_new_command_producer(
            { paths => $payload_paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ) },
            $oversized_request_parsed,
            $payload_dispatch,
          );
    }
    my %before = map { $_ => 1 } @before;
    @oversized_request_files = grep { !$before{$_} } glob( File::Spec->catfile( $state, '*' ) );
}
ok( !$oversized_request_producer && $oversized_request_error =~ /exceeds the size limit/,
    'oversized hook requests are refused before worker spawn' );
is( scalar @oversized_request_files, 0,
    'oversized hook request refusal removes its temporary output and result files' );
my ( $output_allocation_failure_producer, $output_allocation_failure_error );
{
    local $ENV{TMPDIR} = $state;
    local *File::Temp::new = sub { die "synthetic output tempfile allocation failure\n" };
    my $output_allocation_exception = '';
    eval {
        ( $output_allocation_failure_producer, $output_allocation_failure_error ) =
          Developer::Dashboard::WebSocket::_new_command_producer(
            { paths => $payload_paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ) },
            $parsed_zero,
            $payload_dispatch,
          );
        1;
    } or $output_allocation_exception = $@;
    $output_allocation_failure_error ||= $output_allocation_exception;
}
ok( !$output_allocation_failure_producer,
    'initial output tempfile allocation failure refuses the command before worker startup' );
like( $output_allocation_failure_error // '', qr/output could not be prepared/,
    'initial output tempfile allocation failure returns an explicit subscription refusal' );
my ( $allocation_failure_producer, $allocation_failure_error, $allocation_failure_output_path, $allocation_failure_count );
{
    local $ENV{TMPDIR} = $state;
    my $real_tempfile_new = \&File::Temp::new;
    local *File::Temp::new = sub {
        $allocation_failure_count++;
        die "synthetic hook result tempfile allocation failure\n"
          if $allocation_failure_count == 2;
        my $tempfile = $real_tempfile_new->(@_);
        $allocation_failure_output_path = $tempfile->filename;
        return $tempfile;
    };
    my $allocation_failure_exception = '';
    eval {
        ( $allocation_failure_producer, $allocation_failure_error ) =
          Developer::Dashboard::WebSocket::_new_command_producer(
            { paths => $payload_paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ) },
            $parsed_zero,
            $payload_dispatch,
          );
        1;
    } or $allocation_failure_exception = $@;
    $allocation_failure_error ||= $allocation_failure_exception;
}
ok( !$allocation_failure_producer,
    'hook-result tempfile allocation failure refuses the command before worker startup' );
like( $allocation_failure_error // '', qr/hook result could not be prepared/,
    'hook-result tempfile allocation failure returns an explicit subscription refusal' );
ok( $allocation_failure_output_path && !-e $allocation_failure_output_path,
    'hook-result tempfile allocation failure removes the already-created output logfile' );
my ( $unicode_producer, $unicode_producer_error ) = Developer::Dashboard::WebSocket::_new_command_producer(
    { paths => $payload_paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ) },
    $parsed_zero,
    $payload_dispatch,
);
ok( $unicode_producer, 'hook worker starts with a non-ASCII filesystem path in its request' )
  or diag $unicode_producer_error;
if ($unicode_producer) {
    for ( 1 .. 160 ) {
        Developer::Dashboard::WebSocket::_tick_command(
            { idle_seconds => 1 }, { producers => {}, dying => [] }, $unicode_producer );
        my $current_output = '';
        if ( $unicode_producer->{file} && open my $unicode_poll_fh, '<', $unicode_producer->{file} ) {
            local $/;
            $current_output = <$unicode_poll_fh> // '';
            close $unicode_poll_fh or die "Unable to close UTF-8 command poll: $!";
        }
        last if !$unicode_producer->{hook_pending} && $current_output =~ /skill-zero/;
        sleep 0.025;
    }
    my $unicode_output = '';
    if ( $unicode_producer->{file} && open my $unicode_output_fh, '<', $unicode_producer->{file} ) {
        local $/;
        $unicode_output = <$unicode_output_fh> // '';
        close $unicode_output_fh or die "Unable to close UTF-8 command output: $!";
    }
    like( $unicode_output, qr/skill-hook-zero.*skill-zero/s,
        'JSON worker request round trips a non-ASCII named path and executes its hook and command' );
    Developer::Dashboard::WebSocket::_terminate_command($unicode_producer)
      if $unicode_producer->{pid};
    Developer::Dashboard::WebSocket::_close_producer_files($unicode_producer);
}

# Keep Unicode in the real worker's HOME and skill path as well as in the
# named-path payload above. This crosses the JSON request boundary and then
# proves that the worker can still resolve and execute the command hook.
my $unicode_home = File::Spec->catdir( $state, encode_utf8("home-\x{e9}") );
my $unicode_skill_name = "skill-\x{df}";
make_path($unicode_home);
my $unicode_home_paths = Developer::Dashboard::PathRegistry->new( home => $unicode_home );
my $unicode_skill_dispatch = Developer::Dashboard::SkillDispatcher->new( paths => $unicode_home_paths );
my $unicode_skill_root = $unicode_home_paths->skill_root( encode_utf8($unicode_skill_name) );
my $unicode_zero_command = write_runnable(
    File::Spec->catfile( $unicode_skill_root, 'cli', '0' ),
    q{print "unicode-skill-command-zero\n";},
);
my $unicode_zero_hook = write_runnable(
    File::Spec->catfile( $unicode_skill_root, 'cli', '0.d', '00-unicode-marker.pl' ),
    q{print "unicode-skill-hook-zero\n";},
);
is_deeply(
    [ $unicode_skill_dispatch->command_hook_paths( encode_utf8($unicode_skill_name), '0' ) ],
    [$unicode_zero_hook],
    'parent PathRegistry resolves the non-ASCII skill hook from its UTF-8 filesystem path',
);
my ( $unicode_skill_parsed, $unicode_skill_parse_error ) =
  Developer::Dashboard::WebSocket::_parse_subscription("ws:cmd\@$unicode_skill_name.0");
is( $unicode_skill_parse_error, undef, 'WebSocket parses a non-ASCII skill identity' );
my ( $unicode_skill_producer, $unicode_skill_error ) = Developer::Dashboard::WebSocket::_new_command_producer(
    { paths => $unicode_home_paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ) },
    $unicode_skill_parsed,
    $unicode_skill_dispatch,
);
ok( $unicode_skill_producer, 'real hook worker starts with non-ASCII HOME and skill paths' )
  or diag $unicode_skill_error;
if ($unicode_skill_producer) {
    for ( 1 .. 200 ) {
        local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
        Developer::Dashboard::WebSocket::_tick_command(
            { idle_seconds => 1 }, { producers => {}, dying => [] }, $unicode_skill_producer );
        my $unicode_skill_output = '';
        if ( $unicode_skill_producer->{file} && open my $unicode_skill_fh, '<', $unicode_skill_producer->{file} ) {
            local $/;
            $unicode_skill_output = <$unicode_skill_fh> // '';
            close $unicode_skill_fh or die "Unable to close non-ASCII skill output: $!";
        }
        last if !$unicode_skill_producer->{hook_pending}
          && $unicode_skill_output =~ /unicode-skill-command-zero/;
        sleep 0.025;
    }
    my $unicode_skill_output = '';
    if ( $unicode_skill_producer->{file} && open my $unicode_skill_fh, '<', $unicode_skill_producer->{file} ) {
        local $/;
        $unicode_skill_output = <$unicode_skill_fh> // '';
        close $unicode_skill_fh or die "Unable to close non-ASCII skill result: $!";
    }
    like( $unicode_skill_output, qr/unicode-skill-hook-zero.*unicode-skill-command-zero/s,
        'UTF-8 HOME and skill paths survive the real worker request and execute the hook' );
    Developer::Dashboard::WebSocket::_terminate_command($unicode_skill_producer)
      if $unicode_skill_producer->{pid};
    Developer::Dashboard::WebSocket::_close_producer_files($unicode_skill_producer);
}
unlink $unicode_zero_command if -e $unicode_zero_command;
unlink $unicode_zero_hook if -e $unicode_zero_hook;

# Filesystem names are byte strings on the supported Unix runtimes. This
# fixture proves that an invalid UTF-8 byte is transported without loss.
my $byte_home = File::Spec->catdir( $state, "home-\xFF" );
make_path($byte_home);
my $byte_paths = Developer::Dashboard::PathRegistry->new( home => $byte_home );
my $byte_dispatch = Developer::Dashboard::SkillDispatcher->new( paths => $byte_paths );
my $byte_skill_root = $byte_paths->skill_root('zero-skill');
my $byte_zero_command = write_runnable(
    File::Spec->catfile( $byte_skill_root, 'cli', '0' ),
    q{print "byte-path-command-zero\n";},
);
my $byte_zero_hook = write_runnable(
    File::Spec->catfile( $byte_skill_root, 'cli', '0.d', '00-byte-marker.pl' ),
    q{print "byte-path-hook-zero\n";},
);
my ( $byte_path_producer, $byte_path_error ) = Developer::Dashboard::WebSocket::_new_command_producer(
    { paths => $byte_paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ) },
    $parsed_zero,
    $byte_dispatch,
);
ok( $byte_path_producer, 'hook worker starts with a filesystem path containing a non-UTF-8 byte' )
  or diag $byte_path_error;
if ($byte_path_producer) {
    for ( 1 .. 200 ) {
        local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
        Developer::Dashboard::WebSocket::_tick_command(
            { idle_seconds => 1 }, { producers => {}, dying => [] }, $byte_path_producer );
        my $byte_output = '';
        if ( $byte_path_producer->{file} && open my $byte_poll_fh, '<', $byte_path_producer->{file} ) {
            local $/;
            $byte_output = <$byte_poll_fh> // '';
            close $byte_poll_fh or die "Unable to close byte-path poll: $!";
        }
        last if !$byte_path_producer->{hook_pending}
          && $byte_output =~ /byte-path-command-zero/;
        sleep 0.025;
    }
    my $byte_output = '';
    if ( $byte_path_producer->{file} && open my $byte_output_fh, '<', $byte_path_producer->{file} ) {
        local $/;
        $byte_output = <$byte_output_fh> // '';
        close $byte_output_fh or die "Unable to close byte-path output: $!";
    }
    like( $byte_output, qr/byte-path-hook-zero.*byte-path-command-zero/s,
        'non-UTF-8 filesystem path bytes survive worker JSON and hook lookup' );
    ok( !$byte_path_producer->{hook_request_file}
          || !-e $byte_path_producer->{hook_request_file},
        'completed hook worker request file is removed before command output is polled' );
    Developer::Dashboard::WebSocket::_terminate_command($byte_path_producer)
      if $byte_path_producer->{pid};
    Developer::Dashboard::WebSocket::_close_producer_files($byte_path_producer);
}
unlink $byte_zero_command if -e $byte_zero_command;
unlink $byte_zero_hook if -e $byte_zero_hook;

my ( $producer, $producer_error ) = Developer::Dashboard::WebSocket::_new_command_producer(
    { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ) },
    $parsed_zero,
    $dispatch,
);
ok( $producer, 'WebSocket command road starts command 0' ) or diag $producer_error;
if ($producer) {
    my $producer_state = { producers => {}, dying => [] };
    my $websocket_output = '';
    for ( 1 .. 100 ) {
        Developer::Dashboard::WebSocket::_tick_command(
            { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), idle_seconds => 1 },
            $producer_state, $producer );
        if ( open my $fh, '<', $producer->{file} ) {
            local $/;
            $websocket_output = <$fh> // '';
            close $fh;
        }
        last if $websocket_output =~ /skill-zero:arg/;
        sleep 0.05;
    }
like( $websocket_output, qr/^skill-hook-zero$/m, 'WebSocket command 0 runs its anchored hook marker' );
like( $websocket_output, qr/^skill-zero:arg$/m, 'WebSocket command 0 emits its anchored command marker' );
    Developer::Dashboard::WebSocket::_terminate_command($producer);
    unlink $producer->{file} if $producer->{file} && -e $producer->{file};
}
else {
    fail('WebSocket command 0 emits its command marker');
}

my ( $ordinary_ws_parsed, $ordinary_ws_parse_error ) =
  Developer::Dashboard::WebSocket::_parse_subscription('ws:cmd@zero-skill.ordinary?control-arg');
is( $ordinary_ws_parse_error, undef, 'WebSocket parses ordinary command control syntax' );
my ( $ordinary_ws_producer, $ordinary_ws_error ) = Developer::Dashboard::WebSocket::_new_command_producer(
    { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ) },
    $ordinary_ws_parsed,
    $dispatch,
);
ok( $ordinary_ws_producer, 'WebSocket starts ordinary command control' ) or diag $ordinary_ws_error;
if ($ordinary_ws_producer) {
    my $ordinary_producer_state = { producers => {}, dying => [] };
    my $ordinary_ws_output = '';
    for ( 1 .. 100 ) {
        Developer::Dashboard::WebSocket::_tick_command(
            { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), idle_seconds => 1 },
            $ordinary_producer_state, $ordinary_ws_producer );
        if ( open my $fh, '<', $ordinary_ws_producer->{file} ) {
            local $/;
            $ordinary_ws_output = <$fh> // '';
            close $fh;
        }
        last if $ordinary_ws_output =~ /ordinary-command:control-arg/;
        sleep 0.05;
    }
    like( $ordinary_ws_output, qr/^ordinary-skill-hook$/m,
        'WebSocket ordinary command control runs its hook marker' );
    like( $ordinary_ws_output, qr/^ordinary-command:control-arg$/m,
        'WebSocket ordinary command control emits its command marker' );
    Developer::Dashboard::WebSocket::_terminate_command($ordinary_ws_producer);
    unlink $ordinary_ws_producer->{file} if $ordinary_ws_producer->{file} && -e $ordinary_ws_producer->{file};
}
else {
    fail('WebSocket ordinary command control runs its hook marker');
    fail('WebSocket ordinary command control emits its command marker');
}

my ( $slow_hook_producer, $slow_hook_error );
my $slow_hook_started = Time::HiRes::time();
my $slow_hook_script = write_runnable(
    File::Spec->catfile( $skill, 'cli', '0.d', '01-slow.pl' ),
    q{select undef, undef, undef, 1.5; print "slow-hook-finished\n";},
);
{
    local *Developer::Dashboard::WebSocket::_command_env_overlay = sub { return {} };
    ( $slow_hook_producer, $slow_hook_error ) = Developer::Dashboard::WebSocket::_new_command_producer(
        { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ) },
        $parsed_zero,
        $dispatch,
    );
}
my $slow_hook_elapsed = Time::HiRes::time() - $slow_hook_started;
ok( $slow_hook_elapsed < 0.75, 'WebSocket command producer does not block the serving call while hooks run' )
  or diag sprintf 'hook call took %.3f seconds; producer error: %s', $slow_hook_elapsed, $slow_hook_error // '';
ok( $slow_hook_producer && $slow_hook_producer->{hook_pending},
    'WebSocket keeps a command subscription pending while hooks run' );
ok( $slow_hook_producer && $slow_hook_producer->{hook_pending} && $slow_hook_producer->{pid},
    'WebSocket supervises the hook worker without starting the command before hook completion' );
if ($slow_hook_producer) {
    my $slow_hook_state = { producers => {}, dying => [] };
    for ( 1 .. 100 ) {
        Developer::Dashboard::WebSocket::_tick_command(
            { idle_seconds => 1 }, $slow_hook_state, $slow_hook_producer );
        last if !$slow_hook_producer->{hook_pending};
        sleep 0.05;
    }
    ok( !$slow_hook_producer->{hook_pending} && $slow_hook_producer->{pid},
        'WebSocket starts the command after the asynchronous hook chain completes' );
    Developer::Dashboard::WebSocket::_terminate_command($slow_hook_producer);
    unlink $slow_hook_producer->{file} if $slow_hook_producer->{file} && -e $slow_hook_producer->{file};
}
unlink $slow_hook_script if -e $slow_hook_script;

my $hook_failure_state = { producers => {}, dying => [], clients => {} };
my $hook_failure_client = {
    fd => 901, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
$hook_failure_state->{clients}{ $hook_failure_client->{fd} } = $hook_failure_client;
my $hook_failure_file = File::Spec->catfile( $state, 'hook-worker-malformed.json' );
open my $hook_failure_result_fh, '>', $hook_failure_file
  or die "Unable to prepare malformed hook result: $!";
print {$hook_failure_result_fh} '{not-json';
close $hook_failure_result_fh or die "Unable to close malformed hook result: $!";
my $hook_failure_producer = {
    kind => 'cmd', command => 'zero-skill.0', identity => $parsed_zero->{identity},
    hook_pending => 1, hook_result_file => $hook_failure_file, file => File::Spec->catfile( $state, 'hook-failure.wslog' ),
    subscribers => { $hook_failure_client->{fd} => $hook_failure_client },
    pending_attempts => { $hook_failure_client->{fd} => 'ws:cmd@zero-skill.0' },
    offset => 0, partial => '', in_queue => '',
};
open my $hook_failure_log_fh, '>', $hook_failure_producer->{file}
  or die "Unable to prepare hook failure log: $!";
close $hook_failure_log_fh or die "Unable to close hook failure log: $!";
my $hook_failure_identity = $hook_failure_producer->{identity};
my @hook_failure_warnings;
$hook_failure_state->{producers}{$hook_failure_identity} = $hook_failure_producer;
$hook_failure_state->{clients}{ $hook_failure_client->{fd} } = $hook_failure_client;
$hook_failure_producer->{subscribers}{ $hook_failure_client->{fd} } = $hook_failure_client;
$hook_failure_producer->{pending_attempts}{ $hook_failure_client->{fd} } = 'ws:cmd@zero-skill.0';
$hook_failure_client->{subs}{$hook_failure_identity} = 1;
ok( $hook_failure_producer, 'WebSocket creates a pending producer before hook completion' );
ok( $hook_failure_producer && $hook_failure_producer->{hook_pending},
    'WebSocket retains the failed hook chain as a pending producer until its result is polled' );
if ($hook_failure_producer) {
    local $SIG{__WARN__} = sub { push @hook_failure_warnings, @_ };
    for ( 1 .. 80 ) {
        local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
        Developer::Dashboard::WebSocket::_tick_command(
            { idle_seconds => 1 }, $hook_failure_state, $hook_failure_producer );
        last if !$hook_failure_producer->{hook_pending};
        sleep 0.025;
    }
}
like( join( '', @hook_failure_warnings ), qr/hook result file is malformed/,
    'WebSocket exposes the malformed hook result in its explicit warning' );
like( $hook_failure_client->{out}, qr/Subscription refused/,
    'WebSocket reports a hook worker failure as a subscription refusal' );
ok( !keys %{ $hook_failure_state->{producers} } && !keys %{ $hook_failure_client->{subs} },
    'WebSocket removes a refused pending producer and its client subscription' );

my $pending_identity_state = { producers => {}, dying => [], clients => {} };
my @pending_identity_clients = map {
    {
        fd => $_, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
    }
} ( 902, 903 );
$pending_identity_state->{clients}{ $_->{fd} } = $_ for @pending_identity_clients;
{
    local *Developer::Dashboard::WebSocket::_command_env_overlay = sub { return {} };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_no_editor_now = sub { return 0 };
    my $short_slow_dispatch = bless { %{$dispatch} }, 'Issue766::ShortSlowDispatcher';
    Developer::Dashboard::WebSocket::_route_subscription(
        { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), wide_open => 1 },
        $pending_identity_state, $pending_identity_clients[0], 'ws:cmd@zero-skill.0', undef, undef, $short_slow_dispatch,
    );
    Developer::Dashboard::WebSocket::_route_subscription(
        { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), wide_open => 1 },
        $pending_identity_state, $pending_identity_clients[1], 'ws:cmd@zero-skill.0', undef, undef, $short_slow_dispatch,
    );
}
my ($pending_identity) = keys %{ $pending_identity_state->{producers} };
my $pending_identity_producer = $pending_identity_state->{producers}{$pending_identity};
is( scalar keys %{ $pending_identity_state->{producers} }, 1,
    'same command identity shares one pending WebSocket hook producer' );
is( scalar keys %{ $pending_identity_producer->{subscribers} }, 2,
    'both WebSocket clients attach to the same pending hook producer' );
my $pending_send_client = $pending_identity_clients[0];
{
    local *Developer::Dashboard::WebSocket::_no_editor_now = sub { return 0 };
    local *Developer::Dashboard::WebSocket::_send_refusal = sub { $_[1]{refusal} = $_[3] };
    Developer::Dashboard::WebSocket::_handle_send(
        { windows => ( $^O eq 'MSWin32' ? 1 : 0 ) },
        $pending_identity_state,
        $pending_send_client,
        'ws:cmd@zero-skill.0 input-before-hook-completion',
    );
}
is( $pending_identity_producer->{in_queue}, "input-before-hook-completion\n",
    'WebSocket queues bounded input while the command hook worker is pending' );
Developer::Dashboard::WebSocket::_route_subscription(
    { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), wide_open => 1 },
    $pending_identity_state, $pending_identity_clients[0], 'unsubscribe ws:cmd@zero-skill.0', undef, undef, $dispatch,
);
Developer::Dashboard::WebSocket::_route_subscription(
    { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), wide_open => 1 },
    $pending_identity_state, $pending_identity_clients[1], 'unsubscribe ws:cmd@zero-skill.0', undef, undef, $dispatch,
);
Developer::Dashboard::WebSocket::_reap_idle( { idle_seconds => 0 }, $pending_identity_state );
ok( $pending_identity_state->{producers}{$pending_identity}
        && $pending_identity_producer->{hook_cancelled},
    'an idle pending producer remains tracked until its hook worker can be drained' );
if ( $pending_identity_state->{producers}{$pending_identity} ) {
    for ( 1 .. 80 ) {
        Developer::Dashboard::WebSocket::_tick_command(
            { idle_seconds => 1 }, $pending_identity_state, $pending_identity_producer );
        Developer::Dashboard::WebSocket::_reap_idle( { idle_seconds => 0 }, $pending_identity_state );
        last if !$pending_identity_state->{producers}{$pending_identity};
        sleep 0.025;
    }
}
ok( !keys %{ $pending_identity_state->{producers} },
    'the cancelled pending producer is removed after its hook result is drained' );
ok( !defined $pending_identity_producer->{pid},
    'a cancelled pending hook result never starts its command' );

my $retired_hook_result_file = File::Spec->catfile( $state, 'retired-hook-result.json' );
open my $retired_hook_result_fh, '>:raw', $retired_hook_result_file
  or die "Unable to create retired hook result fixture: $!";
print {$retired_hook_result_fh} encode_json(
    { ok => 1, hook_result => { hooks => {}, result_state => {} } } );
close $retired_hook_result_fh or die "Unable to close retired hook result fixture: $!";
my $replacement_hook_result_file = File::Spec->catfile( $state, 'replacement-hook-result.json' );
open my $replacement_hook_result_fh, '>:raw', $replacement_hook_result_file
  or die "Unable to create replacement hook result fixture: $!";
print {$replacement_hook_result_fh} encode_json(
    { ok => 1, hook_result => { hooks => {}, result_state => {} } } );
close $replacement_hook_result_fh or die "Unable to close replacement hook result fixture: $!";
my ( $retired_old_parsed, $retired_old_parse_error ) =
  Developer::Dashboard::WebSocket::_parse_subscription('ws:cmd:named:zero-skill.0?old');
my ( $retired_replacement_parsed, $retired_replacement_parse_error ) =
  Developer::Dashboard::WebSocket::_parse_subscription('ws:cmd:named:zero-skill.0?replacement');
ok( $retired_old_parsed && !$retired_old_parse_error,
    'retired-run fixture parses the old colon-form command identity' );
ok( $retired_replacement_parsed && !$retired_replacement_parse_error,
    'retired-run fixture parses a replacement under the same command id' );
my $retired_identity = $retired_old_parsed->{identity};
my $retired_old_producer = {
    kind => 'cmd', form => 'colon', name => 'named', command => 'zero-skill.0', args => 'old',
    identity => $retired_identity,
    hook_pending => 1, hook_result_file => $retired_hook_result_file,
    file => File::Spec->catfile( $state, 'retired-command.wslog' ),
    subscribers => {}, pending_attempts => {}, pid => 12345,
    termination_targets => { 12345 => 1 },
    replacement_queue => [], offset => 0, partial => '', in_queue => '',
};
open my $retired_output_fh, '>', $retired_old_producer->{file}
  or die "Unable to create retired command output fixture: $!";
print {$retired_output_fh} "retired output\n";
close $retired_output_fh or die "Unable to close retired command output fixture: $!";
my $retired_new_producer = {
    kind => 'cmd', form => 'colon', name => 'named', command => 'zero-skill.0', args => 'replacement',
    identity => $retired_replacement_parsed->{identity},
    hook_pending => 1, hook_result_file => $replacement_hook_result_file,
    file => File::Spec->catfile( $state, 'replacement-command.wslog' ),
    subscribers => {}, pending_attempts => {}, replacement_for => $retired_old_producer,
    replacement_queue => [], offset => 0, partial => '', in_queue => '',
};
my $retired_run_state = {
    producers => { $retired_identity => $retired_old_producer }, dying => [], clients => {},
};
my @retired_run_starts;
my $retired_target_standing = 1;
{
    local *Developer::Dashboard::WebSocket::_termination_term_step = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_table_snapshot = sub { return ( [], {}, 0 ) };
    local *Developer::Dashboard::WebSocket::_termination_standing = sub { return $retired_target_standing };
    local *Developer::Dashboard::WebSocket::process_exited = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_capture_command_status = sub { return { exit_code => 0 } };
    local *Developer::Dashboard::WebSocket::_start_command_after_hooks = sub {
        my ( $cfg, $producer ) = @_;
        push @retired_run_starts, $producer->{command};
        return ( 1, undef );
    };
    local *Developer::Dashboard::WebSocket::_close_producer_files = sub {
        my ($producer) = @_;
        unlink $producer->{file} if $producer->{file} && -e $producer->{file};
        return 1;
    };
    Developer::Dashboard::WebSocket::_tick_command(
        { idle_seconds => 1 }, $retired_run_state, $retired_new_producer );
    Developer::Dashboard::WebSocket::_tick_command(
        { idle_seconds => 1 }, $retired_run_state, $retired_old_producer );
    my $retired_retry_client = {
        fd => 944, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
    };
    $retired_run_state->{clients}{ $retired_retry_client->{fd} } = $retired_retry_client;
    my $retired_retry_spawns = 0;
    {
        local *Developer::Dashboard::WebSocket::_no_editor_now = sub { return 0 };
        local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
        local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
        local *Developer::Dashboard::WebSocket::_new_command_producer = sub {
            $retired_retry_spawns++;
            return ( { kind => 'cmd', identity => $retired_identity, subscribers => {} }, undef );
        };
        Developer::Dashboard::WebSocket::_route_subscription(
            { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), wide_open => 1 },
            $retired_run_state, $retired_retry_client, 'ws:cmd:named:zero-skill.0?retry',
            undef, undef, $dispatch,
        );
    }
    like( $retired_retry_client->{out}, qr/Subscription refused.*stopping/i,
        'a cancelled producer stays reserved while a descendant termination target remains' );
    is( $retired_retry_spawns, 0,
        'a new subscription cannot start another worker before retired descendants stop' );
    ok( $retired_run_state->{producers}{$retired_identity} == $retired_old_producer,
        'the cancelled identity remains owned until its termination targets settle' );
    $retired_target_standing = 0;
    $retired_old_producer->{killed} = 1;
    delete $retired_old_producer->{termination_targets};
    Developer::Dashboard::WebSocket::_reap_idle( { idle_seconds => 1 }, $retired_run_state );
}
is_deeply( \@retired_run_starts, ['zero-skill.0'],
    'a completed replacement starts while its retired hook-pending command never starts' );
ok( $retired_old_producer->{hook_cancelled} && !$retired_old_producer->{hook_pending},
    'a retired hook-pending run consumes its result only through the cancellation path' );
ok( !-e $retired_hook_result_file,
    'a retired completed hook result is removed during cancellation cleanup' );
ok( !-e $retired_old_producer->{file},
    'a retired command output file is released during cancellation cleanup' );
ok( !exists $retired_run_state->{producers}{$retired_identity},
    'the retired producer record is released after cancellation and termination settle' );

my $join_replacement_client = {
    fd => 945, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $join_replacement_producer = {
    kind => 'cmd', form => 'colon', name => 'named', command => 'zero-skill.0',
    args => 'replacement', identity => $retired_replacement_parsed->{identity},
    pid => 12346, subscribers => {}, pending_attempts => {},
};
my $join_cancelled_old = {
    kind => 'cmd', form => 'colon', name => 'named', command => 'zero-skill.0',
    args => 'old', identity => $retired_old_parsed->{identity}, hook_cancelled => 1,
    terminating_at => time() - 1, termination_targets => { 12345 => 1 }, subscribers => {},
};
my $join_replacement_state = {
    producers => { $join_replacement_producer->{identity} => $join_replacement_producer },
    dying => [$join_cancelled_old], clients => { $join_replacement_client->{fd} => $join_replacement_client },
};
my $join_competing_spawn_count = 0;
{
    local *Developer::Dashboard::WebSocket::_no_editor_now = sub { return 0 };
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_new_command_producer = sub {
        ++$join_competing_spawn_count;
        return ( { kind => 'cmd', identity => $retired_replacement_parsed->{identity}, subscribers => {} }, undef );
    };
    Developer::Dashboard::WebSocket::_route_subscription(
        { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), wide_open => 1 },
        $join_replacement_state, $join_replacement_client,
        'ws:cmd:named:zero-skill.0?replacement', undef, undef, $dispatch,
    );
}
ok( $join_replacement_producer->{subscribers}{ $join_replacement_client->{fd} }
      && $join_replacement_client->{subs}{ $join_replacement_producer->{identity} },
    'a listener can join the running replacement while the old hook producer tears down' );
is( $join_competing_spawn_count, 0,
    'joining the running replacement does not create another worker during old-hook teardown' );

my $terminating_replacement_client = {
    fd => 947, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $terminating_replacement_producer = {
    kind => 'cmd', form => 'colon', name => 'named', command => 'zero-skill.0',
    args => 'replacement', identity => $retired_replacement_parsed->{identity},
    terminating_at => time() - 1, pid => 12348, subscribers => {},
};
my $terminating_replacement_old = {
    kind => 'cmd', form => 'colon', name => 'named', command => 'zero-skill.0',
    args => 'old', identity => $retired_old_parsed->{identity}, hook_cancelled => 1,
    terminating_at => time() - 2, termination_targets => { 12345 => 1 }, subscribers => {},
};
my $terminating_replacement_state = {
    producers => { $terminating_replacement_producer->{identity} => $terminating_replacement_producer },
    dying => [$terminating_replacement_old],
    clients => { $terminating_replacement_client->{fd} => $terminating_replacement_client },
};
my $terminating_replacement_spawn_count = 0;
{
    local *Developer::Dashboard::WebSocket::_no_editor_now = sub { return 0 };
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_new_command_producer = sub {
        ++$terminating_replacement_spawn_count;
        return ( { kind => 'cmd', identity => $retired_replacement_parsed->{identity}, subscribers => {} }, undef );
    };
    Developer::Dashboard::WebSocket::_route_subscription(
        { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), wide_open => 1 },
        $terminating_replacement_state, $terminating_replacement_client,
        'ws:cmd:named:zero-skill.0?replacement', undef, undef, $dispatch,
    );
}
like( $terminating_replacement_client->{out}, qr/Subscription refused.*hooks are stopping/i,
    'a terminating replacement cannot be restarted while its cancelled predecessor still tears down' );
is( $terminating_replacement_spawn_count, 0,
    'a terminating replacement does not start a worker while predecessor targets remain' );
ok( !exists $terminating_replacement_state->{producers}{ $terminating_replacement_producer->{identity} }
      && scalar( grep { $_ == $terminating_replacement_producer }
          @{ $terminating_replacement_state->{dying} } ),
    'the terminating replacement leaves its identity slot but remains tracked while refusing the new worker' );

my $queued_cancel_client = {
    fd => 946, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my ( $queued_cancel_parsed, $queued_cancel_parse_error ) =
  Developer::Dashboard::WebSocket::_parse_subscription('ws:cmd:named:zero-skill.0?retry');
my $queued_cancel_old = {
    kind => 'cmd', form => 'colon', name => 'named', command => 'zero-skill.0', args => 'old',
    identity => $retired_old_parsed->{identity}, hook_cancelled => 1,
    terminating_at => time() - 1, termination_targets => { 12345 => 1 }, subscribers => {},
};
my $queued_cancel_completed = {
    kind => 'cmd', form => 'colon', name => 'named', command => 'zero-skill.0',
    identity => $retired_replacement_parsed->{identity}, args => 'replacement',
    pid => 12347, subscribers => {}, replacement_queue => [
        { parsed => $queued_cancel_parsed, raw => 'ws:cmd:named:zero-skill.0?retry',
          client => $queued_cancel_client },
    ],
};
my $queued_cancel_state = {
    producers => { $queued_cancel_completed->{identity} => $queued_cancel_completed },
    dying => [$queued_cancel_old], clients => { $queued_cancel_client->{fd} => $queued_cancel_client },
};
my $queued_cancel_spawn_count = 0;
{
    local *Developer::Dashboard::WebSocket::_new_command_producer = sub {
        ++$queued_cancel_spawn_count;
        return ( { kind => 'cmd', identity => $queued_cancel_parsed->{identity}, subscribers => {} }, undef );
    };
    local *Developer::Dashboard::WebSocket::_producer_run_id = sub { return 'queued-cancel-run' };
    local *Developer::Dashboard::WebSocket::_owner_label = sub { return 'queued-cancel-owner' };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
    Developer::Dashboard::WebSocket::_start_queued_id_replacement(
        {}, $queued_cancel_state, $queued_cancel_completed,
        $queued_cancel_completed, $dispatch,
    );
}
like( $queued_cancel_client->{out}, qr/Subscription refused.*stopping/i,
    'queued replay refuses a competing replacement while cancelled hook targets remain' );
is( $queued_cancel_spawn_count, 0,
    'queued replay does not start a competing worker while cancelled hook targets remain' );

my $cancel_hook_pid_file = File::Spec->catfile( $state, 'cancel-hook-child.pid' );
my $cancel_hook_body = q{$SIG{TERM} = 'IGNORE';
open my $fh, '>', $ENV{ISSUE766_HOOK_PID_FILE} or die "pid marker: $!";
print {$fh} $$;
close $fh or die "pid marker close: $!";
sleep 30;};
my $cancel_hook_script = write_runnable(
    File::Spec->catfile( $skill, 'cli', '0.d', '99-hang.pl' ),
    $cancel_hook_body,
);
my ( $cancel_hook_parsed, $cancel_hook_parse_error ) =
  Developer::Dashboard::WebSocket::_parse_subscription('ws:cmd@zero-skill.0');
my $cancel_hook_state = { producers => {}, dying => [], clients => {} };
my $cancel_hook_client = {
    fd => 909, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
$cancel_hook_state->{clients}{ $cancel_hook_client->{fd} } = $cancel_hook_client;
{
    local *Developer::Dashboard::WebSocket::_no_editor_now = sub { return 0 };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
    Developer::Dashboard::WebSocket::_route_subscription(
        {
            paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), wide_open => 1,
            command_environment => { %ENV, ISSUE766_HOOK_PID_FILE => $cancel_hook_pid_file },
        },
        $cancel_hook_state, $cancel_hook_client, 'ws:cmd@zero-skill.0', undef, undef, $dispatch,
    );
}
my $cancel_hook_identity = $cancel_hook_parsed->{identity};
my $cancel_hook_producer = $cancel_hook_state->{producers}{$cancel_hook_identity};
for ( 1 .. 200 ) {
    last if -s $cancel_hook_pid_file;
    sleep 0.025;
}
my $cancel_hook_child_pid;
if ( open my $cancel_pid_fh, '<', $cancel_hook_pid_file ) {
    $cancel_hook_child_pid = <$cancel_pid_fh>;
    close $cancel_pid_fh or die "Unable to close cancel hook pid marker: $!";
    chomp $cancel_hook_child_pid if defined $cancel_hook_child_pid;
}
ok( $cancel_hook_child_pid && $cancel_hook_child_pid =~ /\A\d+\z/,
    'a pending hook starts a child that can be supervised' );
ok( $cancel_hook_child_pid && kill( 0, $cancel_hook_child_pid ),
    'the cancellation fixture child is still alive before idle expiry' );
if ($cancel_hook_producer) {
    $cancel_hook_producer->{last_empty_at} = 0;
    delete $cancel_hook_producer->{subscribers}{ $cancel_hook_client->{fd} };
    delete $cancel_hook_client->{subs}{$cancel_hook_identity};
    Developer::Dashboard::WebSocket::_reap_idle( { idle_seconds => 0 }, $cancel_hook_state );
}
my $cancel_retry_client = {
    fd => 910, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
$cancel_hook_state->{clients}{ $cancel_retry_client->{fd} } = $cancel_retry_client;
{
    local *Developer::Dashboard::WebSocket::_no_editor_now = sub { return 0 };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
    Developer::Dashboard::WebSocket::_route_subscription(
        {
            paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), wide_open => 1,
            command_environment => { %ENV, ISSUE766_HOOK_PID_FILE => $cancel_hook_pid_file },
        },
        $cancel_hook_state, $cancel_retry_client, 'ws:cmd@zero-skill.0', undef, undef, $dispatch,
    );
}
like( $cancel_retry_client->{out}, qr/(?:stopping|cancelled|terminating)/i,
    'same-identity retry is refused while the idle hook child is being stopped' );
if ($cancel_hook_producer) {
    my $cancel_forget_while_child_alive = 0;
    my $original_forget_producer = \&Developer::Dashboard::WebSocket::_forget_producer;
    {
        local *Developer::Dashboard::WebSocket::_forget_producer = sub {
            my ( $state, $producer ) = @_;
            if ( $producer == $cancel_hook_producer
                && $cancel_hook_child_pid
                && kill( 0, $cancel_hook_child_pid ) )
            {
                $cancel_forget_while_child_alive++;
            }
            return $original_forget_producer->(@_);
        };
        for ( 1 .. 200 ) {
            Developer::Dashboard::WebSocket::_tick_command(
                { idle_seconds => 1 }, $cancel_hook_state, $cancel_hook_producer );
            Developer::Dashboard::WebSocket::_reap_idle( { idle_seconds => 0 }, $cancel_hook_state );
            last if !$cancel_hook_state->{producers}{$cancel_hook_identity};
            sleep 0.025;
        }
    }
    my $cancel_release_assertion = $^O eq 'MSWin32'
      ? 'Windows Job Object termination stops the hook child before producer identity release'
      : 'a cancelled hook producer is never forgotten while its child is alive';
    is( $cancel_forget_while_child_alive, 0, $cancel_release_assertion );
}
if ( $cancel_hook_child_pid && kill( 0, $cancel_hook_child_pid ) ) {
    my ( $child_state, $child_ppid, $child_pgrp ) = ( 'unknown', 'unknown', 'unknown' );
    if ( open my $proc_stat_fh, '<', "/proc/$cancel_hook_child_pid/stat" ) {
        my $proc_stat = <$proc_stat_fh> // '';
        close $proc_stat_fh or die "Unable to close hook child proc stat: $!";
        ( $child_state, $child_ppid, $child_pgrp ) =
          $proc_stat =~ /\A\d+ \(.*\) (\S) (\d+) (\d+)/;
    }
    my $wchan = 'unavailable';
    if ( open my $proc_wchan_fh, '<', "/proc/$cancel_hook_child_pid/wchan" ) {
        $wchan = <$proc_wchan_fh> // 'unknown';
        close $proc_wchan_fh or die "Unable to close hook child wchan: $!";
        chomp $wchan;
    }
    my $targets = join ',', sort keys %{ $cancel_hook_producer->{termination_targets} || {} };
    diag "hook child pid=$cancel_hook_child_pid state=$child_state ppid=$child_ppid pgrp=$child_pgrp wchan=$wchan worker_pid="
      . ( $cancel_hook_producer->{pid} // 'released' )
      . ' root_token=' . ( $cancel_hook_producer->{root_token} // 'none' )
      . " termination_targets=$targets";
}
ok( !$cancel_hook_child_pid || !kill( 0, $cancel_hook_child_pid ),
    'idle expiry stops the hook child process before the identity is released' );
ok( !$cancel_hook_state->{producers}{$cancel_hook_identity},
    'the idle hook producer is reaped before its identity can be reused' );
if ( $cancel_hook_child_pid && kill( 0, $cancel_hook_child_pid ) ) {
    kill 'KILL', $cancel_hook_child_pid;
    for ( 1 .. 100 ) {
        last if !kill( 0, $cancel_hook_child_pid );
        sleep 0.01;
    }
    die "Unable to reap hook child $cancel_hook_child_pid during test cleanup\n"
      if kill( 0, $cancel_hook_child_pid );
}
unlink $cancel_hook_pid_file if -e $cancel_hook_pid_file;
unlink $cancel_hook_script if -e $cancel_hook_script;

my $retry_after_reap_client = {
    fd => 911, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
$cancel_hook_state->{clients}{ $retry_after_reap_client->{fd} } = $retry_after_reap_client;
{
    local *Developer::Dashboard::WebSocket::_no_editor_now = sub { return 0 };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
    Developer::Dashboard::WebSocket::_route_subscription(
        { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), wide_open => 1 },
        $cancel_hook_state, $retry_after_reap_client, 'ws:cmd@zero-skill.0', undef, undef, $dispatch,
    );
}
my $retry_after_reap_producer = $cancel_hook_state->{producers}{$cancel_hook_identity};
ok( $retry_after_reap_producer && $retry_after_reap_producer != $cancel_hook_producer,
    'the same command identity can start a fresh producer after the hook child is reaped' );
if ($retry_after_reap_producer) {
    for ( 1 .. 80 ) {
        local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
        Developer::Dashboard::WebSocket::_tick_command(
            { idle_seconds => 1 }, $cancel_hook_state, $retry_after_reap_producer );
        last if !$retry_after_reap_producer->{hook_pending};
        sleep 0.025;
    }
    Developer::Dashboard::WebSocket::_terminate_command($retry_after_reap_producer)
      if $retry_after_reap_producer->{pid};
    Developer::Dashboard::WebSocket::_close_producer_files($retry_after_reap_producer);
}

my ( $queued_parsed_a, $queued_parse_error_a ) = Developer::Dashboard::WebSocket::_parse_subscription(
    'ws:cmd:zero-skill:0?queued-a' );
my ( $queued_parsed_b, $queued_parse_error_b ) = Developer::Dashboard::WebSocket::_parse_subscription(
    'ws:cmd:zero-skill:0?queued-b' );
my $queued_client_a = {
    fd => 920, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $queued_client_b = {
    fd => 921, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $queued_state = {
    producers => {}, dying => [], clients => { $queued_client_a->{fd} => $queued_client_a,
        $queued_client_b->{fd} => $queued_client_b },
};
my $queued_completed = {
    replacement_queue => [
        { parsed => $queued_parsed_a, raw => 'd2-declare 501 ws:cmd:zero-skill:0?queued-a',
          declaration_id => '501', client => $queued_client_a },
        { parsed => $queued_parsed_a, raw => 'd2-declare 502 ws:cmd:zero-skill:0?queued-a',
          declaration_id => '502', client => $queued_client_b },
    ],
};
my @queued_declarations;
my $queued_launch_count = 0;
my $queued_started;
{
    local *Developer::Dashboard::WebSocket::_new_command_producer = sub {
        my ( $cfg, $parsed ) = @_;
        ++$queued_launch_count;
        return ({
            kind => 'cmd', form => 'colon', name => $parsed->{name}, command => $parsed->{command},
            args => $parsed->{args}, identity => $parsed->{identity}, hook_pending => 1,
            subscribers => {}, pending_attempts => {},
        }, undef);
    };
    local *Developer::Dashboard::WebSocket::_producer_run_id = sub { return 'queued-run' };
    local *Developer::Dashboard::WebSocket::_owner_label = sub { return 'queued-owner' };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_queue_envelope = sub {
        push @queued_declarations, [@_];
    };
    $queued_started = Developer::Dashboard::WebSocket::_start_queued_id_replacement(
        {}, $queued_state, $queued_completed, undef, $dispatch );
}
is( $queued_launch_count, 1,
    'duplicate queued replacement declarations start one command producer' );
is( scalar keys %{ $queued_started->{subscribers} || {} }, 2,
    'duplicate queued declarations attach both clients to the one producer' );
is( scalar @queued_declarations, 2,
    'each queued declaration keeps its own acceptance envelope' );
is_deeply(
    [ sort map { my %extra = @{$_}[ 3 .. $#{$_} ]; $extra{declaration_id} } @queued_declarations ],
    [ '501', '502' ],
    'queued replacement acceptance envelopes preserve both declaration tokens' );

my $reuse_client_a = {
    fd => 925, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $reuse_client_b = {
    fd => 926, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $reuse_existing = {
    kind => 'cmd', form => 'colon', name => $queued_parsed_a->{name},
    command => $queued_parsed_a->{command}, identity => $queued_parsed_a->{identity},
    args => $queued_parsed_a->{args}, pid => 1, subscribers => {}, pending_attempts => {},
};
my $reuse_state = {
    producers => { $reuse_existing->{identity} => $reuse_existing }, dying => [],
    clients => { $reuse_client_a->{fd} => $reuse_client_a, $reuse_client_b->{fd} => $reuse_client_b },
};
my $reuse_completed = {
    replacement_queue => [
        { parsed => $queued_parsed_a, raw => 'd2-declare 504 ws:cmd:zero-skill:0?reuse-a',
          declaration_id => '504', client => $reuse_client_a },
        { parsed => $queued_parsed_a, raw => 'd2-declare 505 ws:cmd:zero-skill:0?reuse-b',
          declaration_id => '505', client => $reuse_client_b },
    ],
};
my @reuse_declarations;
my $reuse_launch_count = 0;
my $reuse_started;
{
    local *Developer::Dashboard::WebSocket::_new_command_producer = sub {
        ++$reuse_launch_count;
        return ( undef, 'unexpected producer creation' );
    };
    local *Developer::Dashboard::WebSocket::_queue_envelope = sub {
        push @reuse_declarations, [@_];
    };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
    $reuse_started = Developer::Dashboard::WebSocket::_start_queued_id_replacement(
        {}, $reuse_state, $reuse_completed, undef, $dispatch );
}
is( $reuse_launch_count, 0,
    'queued replay reuses an existing producer for the same identity' );
is( $reuse_started, $reuse_existing,
    'queued replay keeps the existing producer in its identity slot' );
is( scalar keys %{ $reuse_existing->{subscribers} }, 2,
    'duplicate queued declarations attach both clients to the existing producer' );
is_deeply(
    [ sort map { my %extra = @{$_}[ 3 .. $#{$_} ]; $extra{declaration_id} } @reuse_declarations ],
    [ '504', '505' ],
    'reuse path acknowledges every queued declaration token with the standing run',
);

my $terminating_client = {
    fd => 927, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $terminating_existing = {
    kind => 'cmd', identity => $queued_parsed_a->{identity}, terminating_at => time() - 1,
    subscribers => {},
};
my $terminating_state = {
    producers => { $terminating_existing->{identity} => $terminating_existing }, dying => [],
    clients => { $terminating_client->{fd} => $terminating_client },
};
my $terminating_completed = {
    replacement_queue => [
        { parsed => $queued_parsed_a, raw => 'ws:cmd:zero-skill:0?after-terminating',
          client => $terminating_client },
    ],
};
my $terminating_created;
{
    local *Developer::Dashboard::WebSocket::_new_command_producer = sub {
        return ({ kind => 'cmd', identity => $queued_parsed_a->{identity},
            subscribers => {}, pending_attempts => {} }, undef);
    };
    local *Developer::Dashboard::WebSocket::_producer_run_id = sub { return 'after-terminating-run' };
    local *Developer::Dashboard::WebSocket::_owner_label = sub { return 'after-terminating-owner' };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    $terminating_created = Developer::Dashboard::WebSocket::_start_queued_id_replacement(
        {}, $terminating_state, $terminating_completed, undef, $dispatch );
}
ok( $terminating_created && $terminating_created != $terminating_existing,
    'queued replay starts a fresh producer after a matching run is terminating' );
is( $terminating_state->{producers}{ $queued_parsed_a->{identity} }, $terminating_created,
    'fresh queued replacement owns the identity slot after displacement' );
is( $terminating_state->{dying}[0], $terminating_existing,
    'terminating producer remains tracked in the dying list after displacement' );

my $disconnected_queued_client = {
    fd => 922, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $disconnected_state = { producers => {}, dying => [], clients => {} };
my $disconnected_completed = {
    replacement_queue => [
        { parsed => $queued_parsed_b, raw => 'ws:cmd:zero-skill:0?queued-b',
          client => $disconnected_queued_client },
    ],
};
my $disconnected_launch_count = 0;
my $disconnected_started;
{
    local *Developer::Dashboard::WebSocket::_new_command_producer = sub {
        ++$disconnected_launch_count;
        return ({ kind => 'cmd', identity => $queued_parsed_b->{identity},
            subscribers => {}, pending_attempts => {} }, undef);
    };
    local *Developer::Dashboard::WebSocket::_producer_run_id = sub { return 'disconnected-run' };
    local *Developer::Dashboard::WebSocket::_owner_label = sub { return 'disconnected-owner' };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    $disconnected_started = Developer::Dashboard::WebSocket::_start_queued_id_replacement(
        {}, $disconnected_state, $disconnected_completed, undef, $dispatch );
}
is( $disconnected_launch_count, 0,
    'a queued replacement for a client removed from the registry never launches' );
ok( !$disconnected_started && !keys %{ $disconnected_state->{producers} },
    'disconnected queued client leaves no producer behind' );

my $draining_queued_client = {
    fd => 924, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'draining',
};
my $draining_state = {
    producers => {}, dying => [], clients => { $draining_queued_client->{fd} => $draining_queued_client },
};
my $draining_completed = {
    replacement_queue => [
        { parsed => $queued_parsed_b, raw => 'ws:cmd:zero-skill:0?draining',
          client => $draining_queued_client },
    ],
};
my $draining_launch_count = 0;
my $draining_started;
{
    local *Developer::Dashboard::WebSocket::_new_command_producer = sub {
        ++$draining_launch_count;
        return ({ kind => 'cmd', identity => $queued_parsed_b->{identity},
            subscribers => {}, pending_attempts => {} }, undef);
    };
    local *Developer::Dashboard::WebSocket::_producer_run_id = sub { return 'draining-run' };
    local *Developer::Dashboard::WebSocket::_owner_label = sub { return 'draining-owner' };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    $draining_started = Developer::Dashboard::WebSocket::_start_queued_id_replacement(
        {}, $draining_state, $draining_completed, undef, $dispatch );
}
is( $draining_launch_count, 0,
    'a registered but draining queued client cannot launch a replacement' );
ok( !$draining_started && !keys %{ $draining_state->{producers} },
    'draining queued client leaves no replacement producer behind' );

my $withdraw_client = {
    fd => 923, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $withdraw_state = { producers => {}, dying => [], clients => { $withdraw_client->{fd} => $withdraw_client } };
my $withdraw_pending = {
    kind => 'cmd', hook_pending => 1, replacement_for => {}, replacement_queue => [
        { parsed => $queued_parsed_b, raw => 'd2-declare 503 ws:cmd:zero-skill:0?queued-b',
          declaration_id => '503', client => $withdraw_client },
    ],
};
$withdraw_state->{producers}{'pending'} = $withdraw_pending;
{
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
    Developer::Dashboard::WebSocket::_route_subscription(
        { windows => ( $^O eq 'MSWin32' ? 1 : 0 ) }, $withdraw_state, $withdraw_client,
        'unsubscribe ws:cmd:zero-skill:0?queued-b', undef, undef, $dispatch,
    );
}
is( scalar @{ $withdraw_pending->{replacement_queue} }, 0,
    'unsubscribe withdraws this client from a pending replacement queue' );
is( $withdraw_client->{out}, '',
    'withdrawing a queued replacement is silent and does not emit a refusal' );

my $withdraw_held_client = {
    fd => 928, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $withdraw_held_producer = {
    kind => 'cmd', form => 'colon', name => $queued_parsed_a->{name},
    command => $queued_parsed_a->{command}, identity => $queued_parsed_a->{identity},
    args => $queued_parsed_a->{args}, subscribers => { 928 => $withdraw_held_client },
};
my $withdraw_held_pending = {
    kind => 'cmd', hook_pending => 1, replacement_for => $withdraw_held_producer,
    replacement_queue => [
        { parsed => $queued_parsed_b, raw => 'ws:cmd:zero-skill:0?queued-b',
          client => $withdraw_held_client },
    ],
};
my $withdraw_held_state = {
    producers => {
        $withdraw_held_producer->{identity} => $withdraw_held_producer,
        pending => $withdraw_held_pending,
    },
    dying => [], clients => { $withdraw_held_client->{fd} => $withdraw_held_client },
};
$withdraw_held_client->{subs}{ $withdraw_held_producer->{identity} } = 1;
{
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
    Developer::Dashboard::WebSocket::_route_subscription(
        { windows => ( $^O eq 'MSWin32' ? 1 : 0 ) }, $withdraw_held_state, $withdraw_held_client,
        'unsubscribe ws:cmd:zero-skill:0?queued-b', undef, undef, $dispatch,
    );
}
is( scalar @{ $withdraw_held_pending->{replacement_queue} }, 0,
    'unsubscribe removes the queued replacement while a prior run is held' );
ok( $withdraw_held_client->{subs}{ $withdraw_held_producer->{identity} },
    'withdrawing a different-args queued replacement preserves the held standing subscription' );
ok( $withdraw_held_producer->{subscribers}{ $withdraw_held_client->{fd} }
      && !defined $withdraw_held_producer->{last_empty_at},
    'held command retains its subscriber and does not start its idle clock after queued withdrawal' );

my $pending_collect_producer = {
    kind => 'cmd', identity => 'pending-collect', pid => 987654,
    hook_cancelled => 1, terminating_at => time() - 2,
    termination_targets => {},
};
my $pending_collect_state = {
    producers => { pending_collect => $pending_collect_producer }, dying => [], clients => {},
};
{
    local *Developer::Dashboard::WebSocket::process_exited = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_collect_ended_producer = sub { return 0 };
    local *Developer::Dashboard::WebSocket::_termination_standing = sub { return 0 };
    local *Developer::Dashboard::WebSocket::_signal_targets = sub { return };
    Developer::Dashboard::WebSocket::_reap_idle( { idle_seconds => 1 }, $pending_collect_state );
}
is( $pending_collect_producer->{pid}, 987654,
    'idle cancellation retains the producer pid while non-blocking collection is pending' );
ok( $pending_collect_state->{producers}{pending_collect}
      && $pending_collect_producer->{hook_cancelled},
    'idle cancellation retains producer ownership while collection is pending' );

my $initial_term_collect_producer = {
    kind => 'cmd', identity => 'initial-term-collect', pid => 987655,
};
{
    local *Developer::Dashboard::WebSocket::process_exited = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_collect_ended_producer = sub { return 0 };
    Developer::Dashboard::WebSocket::_terminate_command($initial_term_collect_producer);
}
is( $initial_term_collect_producer->{pid}, 987655,
    'initial TERM flow retains the producer pid while non-blocking collection is pending' );

my $attach_pending = {
    kind => 'cmd', form => 'colon', name => $queued_parsed_a->{name},
    command => $queued_parsed_a->{command}, identity => $queued_parsed_a->{identity},
    args => $queued_parsed_a->{args}, hook_pending => 1, replacement_for => {},
    subscribers => {},
};
my $attach_pending_state = { producers => { $attach_pending->{identity} => $attach_pending } };
my $attach_selected = Developer::Dashboard::WebSocket::_id_run_for( $attach_pending_state, $queued_parsed_a );
is( $attach_selected, $attach_pending,
    'attach lookup retains a pending producer as fallback when no standing run exists' );
my $attach_standing = {
    kind => 'cmd', form => 'colon', name => $queued_parsed_a->{name},
    command => $queued_parsed_a->{command}, identity => $queued_parsed_a->{identity},
    args => $queued_parsed_a->{args}, hook_pending => 0, subscribers => {},
};
my $attach_preference_state = {
    producers => {
        $attach_pending->{identity} => $attach_pending,
        'standing-run' => $attach_standing,
    },
};
my $attach_preferred = Developer::Dashboard::WebSocket::_id_run_for(
    $attach_preference_state, $queued_parsed_a );
is( $attach_preferred, $attach_standing,
    'attach lookup prefers the existing standing producer over a pending replacement' );

my ( $parsed_input_echo, $input_parse_error ) =
  Developer::Dashboard::WebSocket::_parse_subscription('ws:cmd@zero-skill.input-echo');
my $pending_input_state = { producers => {}, dying => [], clients => {} };
my $pending_input_client = {
    fd => 904, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
$pending_input_state->{clients}{ $pending_input_client->{fd} } = $pending_input_client;
my $pending_input_dispatch = bless { %{$dispatch} }, 'Issue766::ShortSlowDispatcher';
{
    local *Developer::Dashboard::WebSocket::_no_editor_now = sub { return 0 };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    Developer::Dashboard::WebSocket::_route_subscription(
        { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), wide_open => 1 },
        $pending_input_state, $pending_input_client, 'ws:cmd@zero-skill.input-echo', undef, undef,
        $pending_input_dispatch,
    );
}
my ($pending_input_identity) = keys %{ $pending_input_state->{producers} };
my $pending_input_producer = $pending_input_state->{producers}{$pending_input_identity};
{
    local *Developer::Dashboard::WebSocket::_no_editor_now = sub { return 0 };
    local *Developer::Dashboard::WebSocket::_send_refusal = sub { $_[1]{refusal} = $_[3] };
    Developer::Dashboard::WebSocket::_handle_send(
        { windows => ( $^O eq 'MSWin32' ? 1 : 0 ) },
        $pending_input_state,
        $pending_input_client,
        'ws:cmd@zero-skill.input-echo delivered-after-hooks',
    );
}
for ( 1 .. 80 ) {
    {
        local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
        Developer::Dashboard::WebSocket::_tick_command(
            { idle_seconds => 1 }, $pending_input_state, $pending_input_producer );
    }
    last if !$pending_input_producer->{hook_pending};
    sleep 0.025;
}
ok( $pending_input_producer->{pid}, 'WebSocket starts a pending input command after its hooks finish' );
my $pending_input_output = '';
for ( 1 .. 40 ) {
    {
        local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
        Developer::Dashboard::WebSocket::_tick_command(
            { idle_seconds => 1 }, $pending_input_state, $pending_input_producer );
    }
    if ( open my $input_fh, '<', $pending_input_producer->{file} ) {
        local $/;
        $pending_input_output = <$input_fh> // '';
        close $input_fh or die "Unable to close pending input log: $!";
    }
    last if $pending_input_output =~ /received:delivered-after-hooks/;
    sleep 0.025;
}
like( $pending_input_output, qr/received:delivered-after-hooks/,
    'WebSocket delivers input queued before hook completion to the started command' );
Developer::Dashboard::WebSocket::_terminate_command($pending_input_producer);
unlink $pending_input_producer->{file} if $pending_input_producer->{file} && -e $pending_input_producer->{file};

my $threadless_dispatch = bless { %{$dispatch} }, 'Issue766::ShortSlowDispatcher';
my ( $threadless_producer, $threadless_error );
{
    local *Developer::Dashboard::WebSocket::go = sub {
        die "go() could not start an engine thread (this perl may have been built without interpreter threads)\n";
    };
    my $created = eval {
        ( $threadless_producer, $threadless_error ) = Developer::Dashboard::WebSocket::_new_command_producer(
            { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ) },
            $parsed_zero,
            $threadless_dispatch,
        );
        1;
    };
    $threadless_error = $@ if !$created;
}
ok( $threadless_producer && $threadless_producer->{pid},
    'command subscriptions remain usable when GoRoutine cannot start an interpreter worker' )
  or diag $threadless_error // 'no producer returned';
if ($threadless_producer) {
    Developer::Dashboard::WebSocket::_terminate_command($threadless_producer);
    unlink $threadless_producer->{file} if $threadless_producer->{file} && -e $threadless_producer->{file};
}

my ( $environment_producer, $environment_error );
my $environment_hook_script = write_runnable(
    File::Spec->catfile( $skill, 'cli', '0.d', '02-env.pl' ),
    q{print "hook-env:" . ($ENV{ISSUE766_HOOK_INPUT} // '<missing>') . "\n";},
);
{
    local *Developer::Dashboard::WebSocket::_command_env_overlay = sub { return { ISSUE766_HOOK_INPUT => 'from-service' } };
    ( $environment_producer, $environment_error ) = Developer::Dashboard::WebSocket::_new_command_producer(
        {
            paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ),
            command_environment => { ISSUE766_HOOK_INPUT => 'from-service' },
        },
        $parsed_zero,
        $dispatch,
    );
}
{
    local *Developer::Dashboard::WebSocket::_command_env_overlay = sub { return { ISSUE766_HOOK_INPUT => 'from-service' } };
    if ($environment_producer) {
        for ( 1 .. 200 ) {
            Developer::Dashboard::WebSocket::_tick_command(
                { idle_seconds => 1 }, { producers => {}, dying => [] }, $environment_producer );
            last if !$environment_producer->{hook_pending};
            sleep 0.025;
        }
    }
}
my $environment_output = '';
if ( $environment_producer && open my $environment_fh, '<', $environment_producer->{file} ) {
    local $/;
    $environment_output = <$environment_fh> // '';
    close $environment_fh or die "Unable to close environment hook log: $!";
}
if ( $environment_output !~ /hook-env:from-service/ ) {
    my $worker_state = $environment_producer
      && ref $environment_producer->{hook_worker_status} eq 'HASH'
      ? encode_json( $environment_producer->{hook_worker_status} ) : '<not collected>';
    my $result_size = $environment_producer && -e $environment_producer->{hook_result_file}
      ? -s $environment_producer->{hook_result_file} : '<missing>';
    diag( 'environment hook diagnostic: pending=' . ( $environment_producer && $environment_producer->{hook_pending} ? 1 : 0 )
        . ' worker_status=' . $worker_state . ' result_size=' . $result_size
        . ' output=' . substr( $environment_output, -2000 ) );
}
like( $environment_output, qr/hook-env:from-service/,
    'WebSocket hooks inherit the original command environment snapshot' );
if ($environment_producer) {
    Developer::Dashboard::WebSocket::_terminate_command($environment_producer);
    unlink $environment_producer->{file} if $environment_producer->{file} && -e $environment_producer->{file};
}
unlink $environment_hook_script if -e $environment_hook_script;

my ( $idle_producer, $idle_error ) = Developer::Dashboard::WebSocket::_new_command_producer(
    { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ) },
    $parsed_zero,
    $threadless_dispatch,
);
if ($idle_producer) {
    $idle_producer->{last_empty_at} = 42;
    for ( 1 .. 80 ) {
        Developer::Dashboard::WebSocket::_tick_command(
            { idle_seconds => 1 }, { producers => {}, dying => [] }, $idle_producer );
        last if !$idle_producer->{hook_pending};
        sleep 0.025;
    }
    is( $idle_producer->{last_empty_at}, 42,
        'starting a command after hooks preserves its existing idle timestamp' );
    Developer::Dashboard::WebSocket::_terminate_command($idle_producer);
    unlink $idle_producer->{file} if $idle_producer->{file} && -e $idle_producer->{file};
}
else {
    fail('starting a command after hooks preserves its existing idle timestamp');
}

my $replacement_state = { producers => {}, dying => [], clients => {} };
my $replacement_old_client = {
    fd => 905, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $replacement_new_client = {
    fd => 906, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my ( $replacement_old_parsed, $replacement_old_parse_error ) =
  Developer::Dashboard::WebSocket::_parse_subscription('ws:cmd:named:zero-skill.0?old');
my $replacement_old_identity = $replacement_old_parsed->{identity};
my $replacement_old = {
    kind => 'cmd', form => 'colon', name => 'named', command => 'zero-skill.0', args => 'old',
    identity => $replacement_old_identity, pid => 987654321, subscribers => { 905 => $replacement_old_client },
    last_empty_at => undef, terminating_at => undef, killed => 0,
};
$replacement_old_client->{subs}{$replacement_old_identity} = 1;
$replacement_state->{clients}{905} = $replacement_old_client;
$replacement_state->{clients}{906} = $replacement_new_client;
$replacement_state->{producers}{$replacement_old_identity} = $replacement_old;
my ( $replacement_new_parsed, $replacement_parse_error ) =
  Developer::Dashboard::WebSocket::_parse_subscription('ws:cmd:named:zero-skill.0?new');
{
    local *Developer::Dashboard::WebSocket::_no_editor_now = sub { return 0 };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_termination_term_step = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
    Developer::Dashboard::WebSocket::_route_subscription(
        { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), wide_open => 1 },
        $replacement_state, $replacement_new_client, 'ws:cmd:named:zero-skill.0?new', undef, undef,
        $dispatch,
    );
}
ok( !$replacement_old->{terminating_at}
        && $replacement_old_client->{subs}{$replacement_old_identity},
    'a pending replacement keeps the named command and subscribers until startup succeeds' );
my $replacement_new_identity = $replacement_new_parsed->{identity};
my $replacement_new_producer = $replacement_state->{producers}{$replacement_new_identity};
my ( $replacement_competing_parsed, $replacement_competing_parse_error ) =
  Developer::Dashboard::WebSocket::_parse_subscription('ws:cmd:named:zero-skill.0?newer');
my $replacement_competing_client = {
    fd => 912, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
$replacement_state->{clients}{912} = $replacement_competing_client;
my $replacement_competing_spawn_count = 0;
my @replacement_failure_warnings;
{
    local *Developer::Dashboard::WebSocket::_new_command_producer = sub {
        my ( $cfg, $parsed ) = @_;
        $replacement_competing_spawn_count++;
        return (
            {
                kind => 'cmd', form => 'colon', name => $parsed->{name}, command => $parsed->{command},
                args => $parsed->{args}, identity => $parsed->{identity}, hook_pending => 1,
                subscribers => {}, pending_attempts => {}, file => File::Spec->catfile( $state, 'competing.wslog' ),
            },
            undef,
        );
    };
    local *Developer::Dashboard::WebSocket::_no_editor_now = sub { return 0 };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
    Developer::Dashboard::WebSocket::_route_subscription(
        { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), wide_open => 1 },
        $replacement_state, $replacement_competing_client, 'ws:cmd:named:zero-skill.0?newer', undef, undef,
        $dispatch,
    );
}
is( $replacement_competing_spawn_count, 0,
    'a second named replacement is queued without spawning a concurrent hook worker' );
is( $replacement_competing_client->{out}, '',
    'a queued named replacement is not refused while the first hook worker is pending' );
my @pending_named_replacements = grep { $_->{replacement_for} } values %{ $replacement_state->{producers} };
is( scalar @pending_named_replacements, 1,
    'only one pending replacement can stand beside the original named command' );
is( scalar @{ $replacement_new_producer->{replacement_queue} || [] }, 1,
    'the later replacement is held on the first replacement in arrival order' );
my $replacement_late_client = {
    fd => 916, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
$replacement_state->{clients}{916} = $replacement_late_client;
{
    local *Developer::Dashboard::WebSocket::_no_editor_now = sub { return 0 };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
    Developer::Dashboard::WebSocket::_route_subscription(
        { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), wide_open => 1 },
        $replacement_state, $replacement_late_client, 'ws:cmd:named:zero-skill.0?new', undef, undef,
        $dispatch,
    );
}
is_deeply(
    [ map { $_->{parsed}{args} } @{ $replacement_new_producer->{replacement_queue} || [] } ],
    [ 'newer', 'new' ],
    'a repeated pending C after queued D stays behind D in replacement arrival order',
);
if ($replacement_new_producer) {
    local $SIG{__WARN__} = sub { push @replacement_failure_warnings, @_ };
    for ( 1 .. 200 ) {
        local *Developer::Dashboard::WebSocket::_command_env_overlay = sub { return undef };
        local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
        local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
        local *Developer::Dashboard::WebSocket::_new_command_producer = sub {
            my ( $cfg, $parsed ) = @_;
            $replacement_competing_spawn_count++;
            return (
                {
                    kind => 'cmd', form => 'colon', name => $parsed->{name}, command => $parsed->{command},
                    args => $parsed->{args}, identity => $parsed->{identity}, hook_pending => 1,
                    subscribers => {}, pending_attempts => {},
                    file => File::Spec->catfile( $state, 'competing.wslog' ),
                },
                undef,
            );
        };
        Developer::Dashboard::WebSocket::_tick_command(
            { idle_seconds => 1 }, $replacement_state, $replacement_new_producer );
        last if !$replacement_state->{producers}{$replacement_new_identity};
        sleep 0.025;
    }
}
like( join( '', @replacement_failure_warnings ), qr/skill environment could not be loaded/,
    'WebSocket exposes a failed replacement environment in its explicit warning' );
ok( !$replacement_old->{terminating_at}
        && $replacement_old_client->{subs}{$replacement_old_identity}
        && $replacement_state->{producers}{$replacement_old_identity},
    'a failed pending replacement leaves the existing named command intact' );
is( $replacement_competing_spawn_count, 1,
    'the queued replacement starts after the first replacement fails' );
my $replacement_competing_producer = $replacement_state->{producers}{ $replacement_competing_parsed->{identity} };
ok( $replacement_competing_producer
        && $replacement_competing_producer->{replacement_for} == $replacement_old,
    'the queued replacement still targets the last successfully running command' );
delete $replacement_state->{producers}{ $replacement_competing_parsed->{identity} };

my $successful_replacement_state = { producers => {}, dying => [], clients => {} };
my $successful_replacement_old_client = {
    fd => 907, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $successful_replacement_new_client = {
    fd => 908, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $successful_queued_replacement_client = {
    fd => 913, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $successful_replacement_old = {
    kind => 'cmd', form => 'colon', name => 'named', command => 'zero-skill.0', args => 'old',
    identity => $replacement_old_identity, pid => 987654322,
    subscribers => { 907 => $successful_replacement_old_client },
    last_empty_at => undef, terminating_at => undef, killed => 0,
};
$successful_replacement_old_client->{subs}{$replacement_old_identity} = 1;
$successful_replacement_state->{clients}{907} = $successful_replacement_old_client;
$successful_replacement_state->{clients}{908} = $successful_replacement_new_client;
$successful_replacement_state->{clients}{913} = $successful_queued_replacement_client;
$successful_replacement_state->{producers}{$replacement_old_identity} = $successful_replacement_old;
my $successful_replacement_new_identity = $replacement_new_parsed->{identity};
my $successful_replacement_slot = 'issue766-successful-replacement';
Developer::Dashboard::GoRoutine::channel( slot => $successful_replacement_slot, 1 );
my $successful_replacement_new_producer = {
    kind => 'cmd', form => 'colon', name => 'named', command => 'zero-skill.0', args => 'new',
    identity => $successful_replacement_new_identity, hook_pending => 1,
    hook_slot => $successful_replacement_slot, hook_preflight_env => {}, hook_path => $top_command,
    hook_args => [], pending_attempts => {}, subscribers => { 908 => $successful_replacement_new_client },
    file => File::Spec->catfile( $state, 'successful-replacement.wslog' ), offset => 0,
    partial => '', in_queue => '', replacement_for => $successful_replacement_old,
    exit_status => { exit_code => 0, signal => undef },
    hook_dispatcher => $dispatch,
    replacement_queue => [
        {
            parsed => $replacement_competing_parsed,
            raw => 'ws:cmd:named:zero-skill.0?newer',
            client => $successful_queued_replacement_client,
        },
    ],
};
my $successful_replacement_log_path = $successful_replacement_new_producer->{file};
open my $successful_replacement_log, '>', $successful_replacement_log_path
  or die "Unable to prepare replacement log: $!";
close $successful_replacement_log or die "Unable to close replacement log: $!";
$successful_replacement_new_client->{subs}{$successful_replacement_new_identity} = 1;
$successful_replacement_state->{producers}{$successful_replacement_new_identity} =
  $successful_replacement_new_producer;
Developer::Dashboard::GoRoutine::channel( send => $successful_replacement_slot,
    { ok => 1, hook_result => { hooks => {}, result_state => {} } } );
Developer::Dashboard::GoRoutine::channel( close => $successful_replacement_slot );
{
    local *Developer::Dashboard::WebSocket::spawn = sub { return 424242 };
    local *Developer::Dashboard::WebSocket::_capture_root_token = sub { return 'issue766-fake-root' };
    local *Developer::Dashboard::WebSocket::process_exited = sub { return 0 };
    local *Developer::Dashboard::WebSocket::_table_snapshot = sub { return ( undef, [], 1 ) };
    local *Developer::Dashboard::WebSocket::_warn_table_absent = sub { return };
    local *Developer::Dashboard::WebSocket::_termination_term_step = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_new_command_producer = sub {
        my ( $cfg, $parsed ) = @_;
        return (
            {
                kind => 'cmd', form => 'colon', name => $parsed->{name}, command => $parsed->{command},
                args => $parsed->{args}, identity => $parsed->{identity}, hook_pending => 1,
                subscribers => {}, pending_attempts => {},
                file => File::Spec->catfile( $state, 'successful-queued-replacement.wslog' ),
            },
            undef,
        );
    };
    Developer::Dashboard::WebSocket::_tick_command(
        { windows => ( $^O eq 'MSWin32' ? 1 : 0 ), idle_seconds => 1 },
        $successful_replacement_state, $successful_replacement_new_producer,
    );
}
ok( $successful_replacement_old->{terminating_at}
        && !$successful_replacement_old_client->{subs}{$replacement_old_identity}
        && $successful_replacement_old_client->{subs}{$successful_replacement_new_identity}
        && $successful_replacement_new_producer->{subscribers}{907}
        && $successful_replacement_new_producer->{pid},
    'a successful pending replacement transfers subscribers and terminates the old command after spawn' );
ok( !exists $successful_replacement_new_producer->{exit_status},
    'starting a command clears the cached successful hook-worker exit status' );
my $successful_queued_replacement_producer =
  $successful_replacement_state->{producers}{ $replacement_competing_parsed->{identity} };
ok( $successful_queued_replacement_producer
        && $successful_queued_replacement_producer->{replacement_for} == $successful_replacement_new_producer,
    'a queued replacement after success targets the newly running named command' );
ok( $successful_replacement_old->{terminating_at}
        && $successful_replacement_new_producer->{subscribers}{907}
        && $successful_queued_replacement_producer->{subscribers}{913}
        && !$successful_replacement_old_client->{subs}{$replacement_old_identity},
    'success starts one queued replacement and transfers old subscribers only to the running replacement' );
delete $successful_replacement_state->{producers}{ $replacement_competing_parsed->{identity} };
Developer::Dashboard::WebSocket::_close_producer_files($successful_replacement_new_producer);
unlink $successful_replacement_log_path if -e $successful_replacement_log_path;

my $ordered_queue_state = { producers => {}, dying => [], clients => {} };
my $ordered_queue_old = {
    kind => 'cmd', form => 'colon', name => 'named', command => 'zero-skill.0', args => 'old',
    identity => $replacement_old_identity, subscribers => {},
};
$ordered_queue_state->{producers}{$replacement_old_identity} = $ordered_queue_old;
my @ordered_queue_entries;
my @ordered_queue_clients;
for my $entry ( [ red => 'red' ], [ blue => 'blue' ], [ red => 'red' ] ) {
    my ( $label, $argument ) = @{$entry};
    my ( $parsed, $error ) = Developer::Dashboard::WebSocket::_parse_subscription(
        "ws:cmd:named:zero-skill.0?$argument" );
    die "Unable to parse ordered queue fixture: $error" if !$parsed;
    my $client = {
        fd => 930 + @ordered_queue_clients, peer_is_loopback => 1,
        subs => {}, ended_subs => {}, out => '', phase => 'ready',
    };
    push @ordered_queue_clients, $client;
    $ordered_queue_state->{clients}{ $client->{fd} } = $client;
    push @ordered_queue_entries, {
        parsed => $parsed, raw => "ws:cmd:named:zero-skill.0?$argument", client => $client,
    };
}
my $ordered_queue_completed = { replacement_queue => \@ordered_queue_entries };
my $ordered_queue_started;
{
    local *Developer::Dashboard::WebSocket::_new_command_producer = sub {
        my ( $cfg, $parsed ) = @_;
        my $created = {
            kind => 'cmd', form => 'colon', name => $parsed->{name}, command => $parsed->{command},
            args => $parsed->{args}, identity => $parsed->{identity}, hook_pending => 1,
            subscribers => {}, pending_attempts => {},
        };
        $ordered_queue_started = $created;
        return ( $created, undef );
    };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    Developer::Dashboard::WebSocket::_start_queued_id_replacement(
        { windows => ( $^O eq 'MSWin32' ? 1 : 0 ) }, $ordered_queue_state,
        $ordered_queue_completed, $ordered_queue_old, $dispatch,
    );
}
is( $ordered_queue_started->{args}, 'red',
    'queued C,D,C starts the first C replacement first' );
is_deeply(
    [ map { $_->{parsed}{args} } @{ $ordered_queue_started->{replacement_queue} || [] } ],
    [ 'blue', 'red' ],
    'queued C,D,C keeps the later C behind intervening D in arrival order',
);

my ( $standing_repeat_parsed, $standing_repeat_error ) =
  Developer::Dashboard::WebSocket::_parse_subscription('ws:cmd:named:zero-skill.0?red');
my ( $pending_middle_parsed, $pending_middle_error ) =
  Developer::Dashboard::WebSocket::_parse_subscription('ws:cmd:named:zero-skill.0?blue');
my ( $queued_after_parsed, $queued_after_error ) =
  Developer::Dashboard::WebSocket::_parse_subscription('ws:cmd:named:zero-skill.0?green');
die "Unable to parse standing-repeat fixture: $standing_repeat_error $pending_middle_error $queued_after_error"
  if !$standing_repeat_parsed || !$pending_middle_parsed || !$queued_after_parsed;
my $standing_repeat_run = {
    kind => 'cmd', form => 'colon', name => $standing_repeat_parsed->{name},
    command => $standing_repeat_parsed->{command}, identity => $standing_repeat_parsed->{identity},
    args => $standing_repeat_parsed->{args}, subscribers => {}, terminating_at => time(),
};
my $pending_middle_client = {
    fd => 940, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $queued_middle_client = {
    fd => 941, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $standing_repeat_client = {
    fd => 942, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $pending_middle = {
    kind => 'cmd', form => 'colon', name => $pending_middle_parsed->{name},
    command => $pending_middle_parsed->{command}, identity => $pending_middle_parsed->{identity},
    args => $pending_middle_parsed->{args}, hook_pending => 1,
    replacement_for => $standing_repeat_run,
    replacement_queue => [
        { parsed => $queued_after_parsed, raw => 'ws:cmd:named:zero-skill.0?green',
          client => $queued_middle_client },
    ],
    subscribers => {},
};
my $standing_repeat_state = {
    producers => {
        $standing_repeat_run->{identity} => $standing_repeat_run,
        $pending_middle->{identity} => $pending_middle,
    },
    dying => [],
    clients => {
        $pending_middle_client->{fd} => $pending_middle_client,
        $queued_middle_client->{fd} => $queued_middle_client,
        $standing_repeat_client->{fd} => $standing_repeat_client,
    },
};
{
    local *Developer::Dashboard::WebSocket::_no_editor_now = sub { return 0 };
    Developer::Dashboard::WebSocket::_route_subscription(
        { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), wide_open => 1 },
        $standing_repeat_state, $standing_repeat_client,
        'ws:cmd:named:zero-skill.0?red', undef, undef, $dispatch,
    );
}
is_deeply(
    [ map { $_->{parsed}{args} } @{ $pending_middle->{replacement_queue} } ],
    [ 'green', 'red' ],
    'a terminating standing A queues after an already queued C while B is pending',
);
ok( !$standing_repeat_client->{subs}{ $standing_repeat_run->{identity} }
      && !$standing_repeat_run->{subscribers}{ $standing_repeat_client->{fd} },
    'a terminating standing A does not bypass the pending replacement queue',
);

my $direct_pending_client = {
    fd => 943, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $direct_pending_producer = {
    kind => 'cmd', form => 'colon', name => $pending_middle_parsed->{name},
    command => $pending_middle_parsed->{command}, identity => $pending_middle_parsed->{identity},
    args => $pending_middle_parsed->{args}, hook_pending => 1,
    replacement_for => $standing_repeat_run, replacement_queue => [], subscribers => {},
};
my $direct_pending_state = {
    producers => { $direct_pending_producer->{identity} => $direct_pending_producer },
    dying => [], clients => { $direct_pending_client->{fd} => $direct_pending_client },
};
{
    local *Developer::Dashboard::WebSocket::_no_editor_now = sub { return 0 };
    Developer::Dashboard::WebSocket::_route_subscription(
        { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ), wide_open => 1 },
        $direct_pending_state, $direct_pending_client,
        'ws:cmd:named:zero-skill.0?blue', undef, undef, $dispatch,
    );
}
ok( $direct_pending_producer->{subscribers}{ $direct_pending_client->{fd} }
      && $direct_pending_client->{subs}{ $direct_pending_producer->{identity} },
    'a repeat of the active pending producer attaches directly when its queue is empty',
);
is( scalar @{ $direct_pending_producer->{replacement_queue} }, 0,
    'a direct pending-producer join does not create a queued replacement entry',
);

my $forget_identity = 'issue766-forget-identity';
my $forget_old = { identity => $forget_identity };
my $forget_replacement = { identity => $forget_identity };
my $forget_state = { producers => { $forget_identity => $forget_replacement }, dying => [$forget_old] };
Developer::Dashboard::WebSocket::_forget_producer( $forget_state, $forget_old );
is( $forget_state->{producers}{$forget_identity}, $forget_replacement,
    '_forget_producer preserves a different record that owns the same identity slot' );
is_deeply( $forget_state->{dying}, [],
    '_forget_producer still removes the old record from the dying list' );

my $cancelled_queue_state = { producers => {}, dying => [], clients => {} };
my $cancelled_queue_client = {
    fd => 914, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $cancelled_queue_identity = 'cmd:named:zero-skill.0?cancelled';
my $cancelled_queue_producer = {
    kind => 'cmd', identity => $replacement_new_identity, hook_cancelled => 1,
    terminating_at => time() - 5, killed => 1, termination_targets => {},
    subscribers => {}, replacement_queue => [
        {
            parsed => $replacement_competing_parsed,
            raw => $cancelled_queue_identity,
            client => $cancelled_queue_client,
        },
    ],
};
$cancelled_queue_state->{clients}{914} = $cancelled_queue_client;
$cancelled_queue_state->{producers}{ $cancelled_queue_producer->{identity} } = $cancelled_queue_producer;
{
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
    Developer::Dashboard::WebSocket::_reap_idle( { idle_seconds => 1 }, $cancelled_queue_state );
}
like( $cancelled_queue_client->{out}, qr/Subscription refused.*cancel/i,
    'cancellation explicitly refuses queued replacement requests' );
ok( !exists $cancelled_queue_state->{producers}{ $cancelled_queue_producer->{identity} },
    'cancelled pending producer is released after its queued clients are refused' );

my $immediate_cancel_state = { producers => {}, dying => [], clients => {} };
my $immediate_cancel_client = {
    fd => 917, peer_is_loopback => 1, subs => {}, ended_subs => {}, out => '', phase => 'ready',
};
my $immediate_cancel_identity = 'cmd:named:zero-skill.0?immediate-cancel';
my $immediate_cancel_producer = {
    kind => 'cmd', identity => $immediate_cancel_identity, hook_pending => 1,
    pid => 9171, termination_targets => { 9171 => 1 },
    last_empty_at => time() - 2, subscribers => {}, replacement_queue => [
        {
            parsed => $replacement_competing_parsed,
            raw => 'ws:cmd:named:zero-skill.0?newer',
            client => $immediate_cancel_client,
        },
    ],
};
$immediate_cancel_state->{clients}{917} = $immediate_cancel_client;
$immediate_cancel_state->{producers}{$immediate_cancel_identity} = $immediate_cancel_producer;
{
    local *Developer::Dashboard::WebSocket::_table_snapshot = sub { return ( [], [], 0 ) };
    local *Developer::Dashboard::WebSocket::_termination_term_step = sub {
        my ( undef, undef, $producer ) = @_;
        $producer->{pid} = undef;
        delete $producer->{termination_targets};
        return 1;
    };
    local *Developer::Dashboard::WebSocket::_flush_client = sub { return };
    Developer::Dashboard::WebSocket::_reap_idle( { idle_seconds => 1 }, $immediate_cancel_state );
}
like( $immediate_cancel_client->{out}, qr/Subscription refused.*cancel/i,
    'immediate hook TERM collection refuses queued replacement requests' );
ok( !exists $immediate_cancel_state->{producers}{$immediate_cancel_identity},
    'immediately collected cancelled hook producer is released after its queued clients are refused' );

my $ordered_hook_log = File::Temp->new( UNLINK => 1, SUFFIX => '.wslog' );
my $ordered_hook_log_path = $ordered_hook_log->filename;
close $ordered_hook_log or die "Unable to close $ordered_hook_log_path: $!";
my $ordered_hook_result = {
    hooks => {
        '90-home.pl'    => { stdout => "home-hook-first\n", stderr => '' },
        '10-project.pl' => { stdout => "project-hook-second\n", stderr => '' },
    },
    hook_order => [ '90-home.pl', '10-project.pl' ],
};
ok( Developer::Dashboard::WebSocket::_write_command_hook_output( $ordered_hook_log_path, $ordered_hook_result ),
    'WebSocket records hook output from multiple layers' );
open my $ordered_hook_fh, '<:raw', $ordered_hook_log_path
  or die "Unable to read $ordered_hook_log_path: $!";
my $ordered_hook_output = do { local $/; <$ordered_hook_fh> // '' };
close $ordered_hook_fh or die "Unable to close $ordered_hook_log_path: $!";
is(
    $ordered_hook_output,
    "home-hook-first\nproject-hook-second\n",
    'WebSocket preserves hook execution order across skill layers',
);

my $channel_spec = $dispatch->command_spec( 'zero-skill', '0' );
my $large_hook_channel_overlay;
{
    local $Developer::Dashboard::Runtime::Result::CHANNEL_USE_NAMED_PATH = 1;
    $large_hook_channel_overlay = Developer::Dashboard::WebSocket::_command_env_overlay(
        {
            paths => $paths,
            command_environment => {
                RESULT => 'stale-host-result', RESULT_FILE => 'stale-host-result-file',
                LAST_RESULT => 'stale-host-last-result', LAST_RESULT_FILE => 'stale-host-last-result-file',
            },
        },
        $dispatch,
        'zero-skill',
        $channel_spec,
        {
            hooks => {},
            result_state => { 'large-hook.pl' => { stdout => ( 'x' x 70000 ), stderr => '', exit_code => 0 } },
        },
    );
}
is( $large_hook_channel_overlay->{RESULT}, '',
    'file-backed hook results clear the inherited inline RESULT channel' );
ok( $large_hook_channel_overlay->{RESULT_FILE}
        && -f $large_hook_channel_overlay->{RESULT_FILE},
    'file-backed hook results replace the inherited RESULT_FILE channel' );
my $large_hook_channel_path = $large_hook_channel_overlay->{RESULT_FILE};
is( $large_hook_channel_overlay->{LAST_RESULT}, '',
    'hook result overlays clear the inherited inline LAST_RESULT channel' );
is( $large_hook_channel_overlay->{LAST_RESULT_FILE}, '',
    'hook result overlays clear the inherited LAST_RESULT_FILE channel' );
Developer::Dashboard::Runtime::Result::clear_current();
ok( !-e $large_hook_channel_path,
    'clearing a file-backed hook result removes its producer-owned tempfile' );

my $live_result_log = File::Temp->new( UNLINK => 0, SUFFIX => '.wslog' );
my $live_result_log_path = $live_result_log->filename;
close $live_result_log or die "Unable to close $live_result_log_path: $!";
my $live_result_owner = { kind => 'cmd', file => $live_result_log_path };
my $live_result_overlay;
{
    local $Developer::Dashboard::Runtime::Result::CHANNEL_USE_NAMED_PATH = 1;
    $live_result_overlay = Developer::Dashboard::WebSocket::_command_env_overlay(
        { paths => $paths, command_environment => {} },
        $dispatch,
        'zero-skill',
        $channel_spec,
        {
            hooks => {},
            result_state => { 'live-hook.pl' => { stdout => ( 'a' x 70000 ), stderr => '', exit_code => 0 } },
            last_result  => { 'previous-hook.pl' => { stdout => ( 'b' x 70000 ), stderr => '', exit_code => 0 } },
        },
        $live_result_owner,
    );
}
my $live_result_path = $live_result_overlay->{RESULT_FILE};
my $live_last_result_path = $live_result_overlay->{LAST_RESULT_FILE};
isnt( $live_result_path // '', '', 'running command receives its file-backed hook result path' );
isnt( $live_last_result_path // '', '', 'running command receives its file-backed previous-result path' );
ok( ref $live_result_owner->{result_channel_files} eq 'ARRAY'
        && @{ $live_result_owner->{result_channel_files} } == 2,
    'running command takes ownership of both file-backed result handles' );
my $other_result_overlay;
{
    local $Developer::Dashboard::Runtime::Result::CHANNEL_USE_NAMED_PATH = 1;
    $other_result_overlay = Developer::Dashboard::WebSocket::_command_env_overlay(
        { paths => $paths, command_environment => {} },
        $dispatch,
        'zero-skill',
        $channel_spec,
        { hooks => {}, result_state => {} },
    );
}
ok( -f $live_result_path,
    'another command preflight preserves a running command named result file' );
ok( -f $live_last_result_path,
    'another command preflight preserves a running command previous-result file' );
open my $live_result_fh, '<:raw', $live_result_path
  or die "Unable to read live command result file $live_result_path: $!";
my $live_result_json = do { local $/; <$live_result_fh> // '' };
close $live_result_fh or die "Unable to close live command result file $live_result_path: $!";
my $live_result_decoded = decode_json($live_result_json);
is( $live_result_decoded->{'live-hook.pl'}{stdout}, 'a' x 70000,
    'running command can still read its hook result after another preflight' );
open my $live_last_result_fh, '<:raw', $live_last_result_path
  or die "Unable to read live command previous-result file $live_last_result_path: $!";
my $live_last_result_json = do { local $/; <$live_last_result_fh> // '' };
close $live_last_result_fh or die "Unable to close live command previous-result file $live_last_result_path: $!";
my $live_last_result_decoded = decode_json($live_last_result_json);
is( $live_last_result_decoded->{'previous-hook.pl'}{stdout}, 'b' x 70000,
    'running command can still read its previous hook result after another preflight' );
Developer::Dashboard::WebSocket::_close_producer_files($live_result_owner);
ok( !-e $live_result_path,
    'running command result tempfile is removed when its producer is torn down' );
ok( !-e $live_last_result_path,
    'running command previous-result tempfile is removed during producer teardown' );

my $preflight_hook_calls = 0;
{
    local *Developer::Dashboard::WebSocket::_command_env_overlay = sub { return undef };
    local *Developer::Dashboard::SkillDispatcher::execute_hooks = sub {
        $preflight_hook_calls++;
        return { hooks => {}, result_state => {} };
    };
    my ( $preflight_producer, $preflight_error ) = Developer::Dashboard::WebSocket::_new_command_producer(
        { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ) },
        $ordinary_ws_parsed,
        $dispatch,
    );
    ok( !$preflight_producer, 'WebSocket refuses an invalid preflight skill environment' );
    like( $preflight_error // '', qr/skill environment could not be loaded/i,
        'WebSocket reports the preflight environment refusal' );
}
is( $preflight_hook_calls, 0, 'WebSocket does not execute hooks when environment preflight fails' );

my $failed_hook_log;
{
    $failed_hook_log = File::Spec->catfile( $state, 'failed-hook-output.wslog' );
    open my $failed_fh, '>', $failed_hook_log or die "Unable to prepare test log: $!";
    close $failed_fh or die "Unable to close test log: $!";
    local *Developer::Dashboard::WebSocket::_write_command_hook_output = sub {
        return 0;
    };
    my $failed_log_producer = {
        kind => 'cmd', command => 'zero-skill.ordinary', identity => 'ws:cmd@zero-skill.ordinary',
        file => $failed_hook_log, hook_preflight_env => {}, subscribers => {}, pending_attempts => {},
    };
    my ( $started, $failed_log_error ) = Developer::Dashboard::WebSocket::_start_command_after_hooks(
        { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ) },
        $failed_log_producer, { hooks => {}, result_state => {} },
    );
    ok( !$started, 'WebSocket refuses to start when hook output cannot be recorded' );
    like( $failed_log_error // '', qr/hook output could not be recorded/i,
        'WebSocket reports the hook output recording refusal' );
    Developer::Dashboard::WebSocket::_refuse_pending_command(
        { paths => $paths, windows => ( $^O eq 'MSWin32' ? 1 : 0 ) },
        { producers => { $failed_log_producer->{identity} => $failed_log_producer } },
        $failed_log_producer, $failed_log_error );
}
ok( defined $failed_hook_log && !-e $failed_hook_log, 'WebSocket removes the temporary log after hook output recording fails' );

my ( $which_stdout, $which_stderr, $which_exit );
my $which_error = '';
{
    local $@;
    my $ok = eval {
        ( $which_stdout, $which_stderr, $which_exit ) = capture {
            Developer::Dashboard::CLI::Which::run_which_command(
                command => 'which',
                args    => ['0'],
            );
        };
        1;
    };
    $which_error = "$@" if !$ok;
}
is( $which_error, '', 'which accepts top-level command 0' );
like( $which_stdout // '', qr/^COMMAND \Q$top_command\E$/m, 'which prints the command-0 path' );
like( $which_stdout // '', qr/^HOOK \Q$top_hook\E$/m, 'which prints the command-0 hook path' );
is_deeply( [ Developer::Dashboard::CLI::Which::_command_hook_files( paths => $paths, command => '0' ) ],
    [$top_hook], 'Which direct hook-file lookup finds the command-0 .d marker' );

my ( $traversal_which_stdout, $traversal_which_stderr, $traversal_which_exit ) = capture {
    system( $^X, '-I', File::Spec->catdir( $repo_root, 'lib' ), $bin, 'which', '../outside-command' );
};
isnt( $traversal_which_exit >> 8, 0, 'which refuses a top-level command path that traverses outside cli' );
unlike( $traversal_which_stdout . $traversal_which_stderr, qr/\Q$outside_command\E|outside-command-marker|outside-hook-marker/,
    'which does not expose or resolve the outside command' );

my $skill_which_error = '';
my $skill_which_stdout = '';
{
    local $@;
    my $ok = eval {
        ( $skill_which_stdout ) = capture {
            Developer::Dashboard::CLI::Which::run_which_command(
                command => 'which',
                args    => ['zero-skill.0'],
            );
        };
        1;
    };
    $skill_which_error = "$@" if !$ok;
}
is( $skill_which_error, '', 'which accepts dotted skill command zero' );
like( $skill_which_stdout, qr/^COMMAND \Q$skill_command\E$/m, 'dotted which prints the exact command-0 path' );
like( $skill_which_stdout, qr/^HOOK \Q$skill_hook\E$/m, 'dotted which prints the exact command-0 hook path' );

my ( $top_stdout, $top_stderr, $top_exit ) = capture {
    system( $^X, '-I', File::Spec->catdir( $repo_root, 'lib' ), $bin, '0', 'arg' );
};
is( $top_exit >> 8, 0, 'd2 0 exits successfully for a top-level custom command' );
like( $top_stdout, qr/^top-hook-zero$/m, 'top-level command 0 runs its anchored hook marker' );
like( $top_stdout, qr/^top-zero:arg$/m, 'top-level command 0 runs its anchored command marker' );
my ( $ordinary_top_stdout, $ordinary_top_stderr, $ordinary_top_exit ) = capture {
    system( $^X, '-I', File::Spec->catdir( $repo_root, 'lib' ), $bin, 'ordinary-top', 'control-arg' );
};
is( $ordinary_top_exit >> 8, 0, 'ordinary top-level custom command remains runnable' );
like( $ordinary_top_stdout, qr/^ordinary-top:control-arg$/m, 'ordinary top-level command preserves its argument marker' );

my ( $traversal_stdout, $traversal_stderr, $traversal_exit ) = capture {
    system( $^X, '-I', File::Spec->catdir( $repo_root, 'lib' ), $bin, '../outside-command' );
};
isnt( $traversal_exit >> 8, 0, 'd2 refuses a top-level command path that traverses outside cli' );
unlike( $traversal_stdout . $traversal_stderr, qr/\Q$outside_command\E|outside-command-marker|outside-hook-marker/,
    'd2 does not execute or expose the outside command' );

my ( $dotted_stdout, $dotted_stderr, $dotted_exit ) = capture {
    system( $^X, '-I', File::Spec->catdir( $repo_root, 'lib' ), $bin, 'zero-skill.0', 'arg' );
};
is( $dotted_exit >> 8, 0, 'd2 skill.0 exits successfully for a skill command named 0' );
like( $dotted_stdout, qr/^skill-hook-zero$/m, 'dotted command road runs the anchored command-0 hook marker' );
like( $dotted_stdout, qr/^skill-zero:arg$/m, 'dotted command road runs the anchored command-0 command marker' );
my ( $composed_cli_stdout, $composed_cli_stderr, $composed_cli_exit ) = capture {
    system( $^X, '-I', File::Spec->catdir( $repo_root, 'lib' ), $bin, '0.0', 'composed-cli-arg' );
};
is( $composed_cli_exit >> 8, 0, 'd2 0.0 exits successfully for skill 0 with command 0' );
like( $composed_cli_stdout, qr/^numeric-skill-hook-zero$/m, 'd2 0.0 runs the hook under skill 0' );
like( $composed_cli_stdout, qr/^numeric-skill-command-zero:composed-cli-arg$/m,
    'd2 0.0 runs command 0 under skill 0 with its argument' );
is( $composed_cli_stderr, '', 'd2 0.0 keeps stderr empty for the composed identity' );

my ( $skills_stdout, $skills_stderr, $skills_exit ) = capture {
    system( $^X, '-I', File::Spec->catdir( $repo_root, 'lib' ), $bin, 'skills', '_exec', 'zero-skill', '0', 'arg' );
};
is( $skills_exit >> 8, 0, 'skills helper exec road accepts command 0' );
like( $skills_stdout, qr/^skill-hook-zero$/m, 'skills helper exec road runs anchored command-0 hook marker' );
like( $skills_stdout, qr/^skill-zero:arg$/m, 'skills helper exec road runs anchored command-0 command marker' );

my ( $usage_stdout, $usage_stderr, $usage_exit ) = capture {
    system( $^X, '-I', File::Spec->catdir( $repo_root, 'lib' ), $bin, 'skills', 'usage', 'zero-skill', '-o', 'json' );
};
is( $usage_exit >> 8, 0, 'public skill usage command succeeds for the fixture skill' );
my $usage_payload = decode_json($usage_stdout);
ok( scalar( grep { defined $_->{name} && $_->{name} eq '0' } @{ $usage_payload->{cli} || [] } ),
    'public skill usage JSON lists command name 0' );

my ( $which_cli_stdout, $which_cli_stderr, $which_cli_exit ) = capture {
    system( $^X, '-I', File::Spec->catdir( $repo_root, 'lib' ), $bin, 'which', 'zero-skill.0' );
};
is( $which_cli_exit >> 8, 0, 'public d2 which succeeds for dotted command 0' );
like( $which_cli_stdout, qr/^COMMAND \Q$skill_command\E$/m, 'public d2 which prints dotted command 0 path' );

my ( $which_zero_stdout, $which_zero_stderr, $which_zero_exit ) = capture {
    system( $^X, '-I', File::Spec->catdir( $repo_root, 'lib' ), $bin, 'which', '0' );
};
is( $which_zero_exit >> 8, 0, 'public d2 which 0 succeeds for the top-level custom command' );
like( $which_zero_stdout, qr/^COMMAND \Q$top_command\E$/m, 'public d2 which 0 prints its exact command path' );

my @dotted_completion = Developer::Dashboard::CLI::Complete::complete(
    words => [ 'd2', 'zero-skill.', '0' ],
    index => 1,
);
ok( scalar( grep { $_ eq 'zero-skill.0' } @dotted_completion ), 'dotted completion includes zero-skill.0' );

my ( $no_args_stdout, $no_args_stderr, $no_args_exit ) = capture {
    system( $^X, '-I', File::Spec->catdir( $repo_root, 'lib' ), $bin );
};
my $expected_d2_usage = <<'EXPECTED_D2_USAGE';
Name:
    d2 - thin command switchboard for Developer Dashboard

Usage:
      d2 help [command [action...]]
      d2 --help | d2 -h
      d2 <command> --help | d2 <command> -h | d2 <command> help
      d2 init
      d2 cpan <module> [module ...]
      d2 complete <index> <word0> <word1> ...
      d2 ask [--claude|--codex|--copilot|--gemini|--nova] [--model M] [--file PATH]... [--new|--reset] [--no-memory] [--docs] [question ...]
      d2 doctor [--fix]
      d2 ps1 [--jobs N] [--cwd PATH] [--mode compact|extended|tmux-status|tmux-status-top|tmux-status-bottom] [--color|--no-color] [--max-age N] [--width N] [--no-indicators]
      d2 paths [-o json|table]
      d2 files
      d2 files [-o json|table]
      d2 path list [-o json|table]
      d2 path resolve <name>
      d2 path add <name> <path> [-c|--create[=MODE]] [-o json|table]
      d2 path add .
      d2 path del <name> [-o json|table]
      d2 path rm <name> [-o json|table]
      d2 path locate <term...> [-o json|table]
      d2 path cdr [name] [term...]
      d2 path complete-cdr <index> <word...>
      d2 path project-root
      d2 file list [-o json|table]
      d2 file resolve <name>
      d2 file add <name> <path> [-c|--create[=MODE]] [-o json|table]
      d2 file del <name> [-o json|table]
      d2 file locate [root-or-alias] <term...> [-o json|table]
      d2 of [--print] [--line N] [--editor CMD] [--online] <file|scope> [pattern...]
      d2 of [--print] grep <grep-args...>
      d2 of [--print] rg <rg-args...>
      d2 open-file [--print] [--line N] [--editor CMD] [--online] <file|scope> [pattern...]
      d2 open-file [--print] grep <grep-args...>
      d2 open-file [--print] rg <rg-args...>
      d2 workspace <workspace-ref> [-c]
      d2 workspace <path-alias> (-c|-C) (-d|--docker)
      d2 jq [path] [file]
      d2 yq [path] [file]
      d2 tomq [path] [file]
      d2 propq [path] [file]
      d2 iniq [path] [file]
      d2 csvq [path] [file]
      d2 xmlq [path] [file]
      d2 encode < input.txt
      d2 decode < token.txt
      d2 indicator set <name> <label> <icon> <status>
      d2 indicator list
      d2 indicator refresh-core [cwd]
      d2 collector write-result <name> <exit_code>
      d2 collector status <name>
      d2 collector list [-o json|table|csv]
      d2 collector job <name>
      d2 collector output <name>
      d2 collector inspect <name>
      d2 collector log [name] [-t] [-f] [--tail <lines>|--tail=<lines>] [-n <lines>]
      d2 collector run <name>
      d2 collector start <name>
      d2 collector stop [name] [-o json|table] [--host <host>] [--port <port>] [--workers <count>] [--ssl|--no-ssl]
      d2 collector restart [name] [-o json|table] [--host <host>] [--port <port>] [--workers <count>] [--ssl|--no-ssl]
      d2 housekeeper [--dry-run]
      d2 skills install [--notest] [-b|--branch branch] [-o json|table] <git-url-or-local-dir> ...
      d2 skills install
      d2 skills install --ddfile [--notest] [-o json|table]
      d2 skills enable <repo-name> [-o json|table]
      d2 skills disable <repo-name> [-o json|table]
      d2 skills uninstall <repo-name> [-o json|table]
      d2 skills list [-o json|table]
      d2 skills usage <repo-name> [-o json|table]
      d2 which [--edit] <cmd>|<skill>.<cmd>|<skill1>.<skill2>...<cmd>
      d2 config init
      d2 config show
      d2 api [ls] [--key <name>] [-o json|table]
      d2 api add --key <name> [--secret <raw>|--maybe-secret <raw>] [--route /ajax/...]... [-o json|table]
      d2 api rm --key <name> [--route /ajax/...] [-o json|table]
      d2 auth add-user <username> [--password-stdin]
      d2 auth list-users
      d2 auth remove-user <username>
      d2 page new [id] [title]
      d2 page save <id>
      d2 page list
      d2 page show <id>
      d2 page encode [id]
      d2 page decode [token]
      d2 page urls <id>
      d2 page render [id|file]
      d2 page source <id|token>
      d2 action run <page_id> <action_id>
      d2 docker compose [--addon NAME] [--mode NAME] [--service NAME] [--project DIR] [--dry-run] <compose-args...>
      d2 docker compose [options] --dry-run
      d2 docker list [--enabled|--disabled]
      d2 docker enable <service> [service...]
      d2 docker disable <service> [service...]
      d2 docker development {enable|disable} <service> [service...]
      d2 serve [--host HOST] [--port PORT] [--workers N] [--ssl|--no-ssl] [--foreground] [--no-editor|--no-endit] [--no-indicators|--no-indicator]
      d2 serve logs [-t] [-f] [--tail N|--tail=N] [-n N]
      d2 serve workers <N> [--host HOST] [--port PORT]
      d2 log [-t] [-f] [web|all] [--tail N|--tail=N] [-n N]
      d2 stop [web] [-o json|table] [--host HOST] [--port PORT] [--workers N] [--ssl|--no-ssl]
      d2 restart [web] [-o json|table] [--host HOST] [--port PORT] [--workers N] [--ssl|--no-ssl]
      d2 shell [bash|zsh|sh|ps|powershell|pwsh]
      d2 upgrade [--dry-run]
      d2 version
      d2 <custom-subcommand> [args...]
      d2 <skill>.<command> [args...]
      d2 <skill> [args...]

    The query commands take a file and a query in either order, read
    standard input with no file, and accept a dotted path or a Perl
    expression over $d as the query. The first argument naming an existing
    file is taken as the input file, so a plain query that also names a file
    is read as that file instead of querying standard input; write it quoted
    for the shell as '$d.foo' to keep it a query, provided no file of that
    literal name exists either. Every other word joins the query, so a
    second filename is query text, not a second input. A plain path needs no
    quoting trick for punctuation: "my-key", "a.b" where "a.b" is itself a
    key, and a key with a space all resolve, because traversal tries the
    whole remaining dotted string as a key first. Only the "$d." form is
    restricted to letters, digits and underscores in each segment, an
    expression must mention $d or it is read as a path, "$d." alone dies as
    Perl syntax, and a null result prints a blank line. Workspace "-C" needs
    "-d" or "--docker", and Docker needs "-c" or "-C" with a registered path
    alias. A Compose "--dry-run" needs no Compose arguments and prints the
    resolved configuration. "pjq", "pyq", "ptomq", "pjp", "skill" and "logs"
    remain compatibility aliases for "jq", "yq", "tomq", "propq", "skills"
    and "log". "d2 <skill>" runs an installed skill that carries its own
    cli/__init__ self-script, when no built-in or custom command of that
    name matches first. The help catalogue carries the same surface in full:
    "d2 help <command> [action...]" prints its usage, options and arguments,
    and that catalogue is the one list this synopsis is checked against by
    hand.

EXPECTED_D2_USAGE
is( $no_args_exit >> 8, 1, 'public d2 with no command returns its exact missing-command usage status' );
is( $no_args_stdout, $expected_d2_usage, 'public d2 with no command prints the complete exact usage bytes' );
is( $no_args_stderr, '', 'public d2 with no command keeps stderr exactly empty' );
my ( $empty_stdout, $empty_stderr, $empty_exit ) = capture {
    system( $^X, '-I', File::Spec->catdir( $repo_root, 'lib' ), $bin, '' );
};
is( $empty_exit >> 8, 1, 'public d2 with an empty command returns its exact missing-command usage status' );
like( $empty_stdout, qr/^Usage:/m, 'public d2 with an empty command prints usage' );
is( $empty_stderr, '', 'public d2 with an empty command keeps stderr exactly empty' );
is( $empty_stdout, $no_args_stdout, 'empty and absent d2 command inputs produce byte-identical usage output' );

my ( $exec_missing_stdout, $exec_missing_stderr, $exec_missing_exit ) = capture {
    system( $^X, '-I', File::Spec->catdir( $repo_root, 'lib' ), $bin, 'skills', '_exec', 'zero-skill' );
};
is( $exec_missing_exit >> 8, 255, 'public skills _exec with no command returns the exact usage failure status' );
is( $exec_missing_stderr, "Usage: d2 <skill-name>.<command> [args...]\n",
    'public skills _exec with no command prints exact usage bytes' );
is( $exec_missing_stdout, '', 'public skills _exec with no command keeps stdout exactly empty' );
my ( $exec_empty_stdout, $exec_empty_stderr, $exec_empty_exit ) = capture {
    system( $^X, '-I', File::Spec->catdir( $repo_root, 'lib' ), $bin, 'skills', '_exec', 'zero-skill', '' );
};
is( $exec_empty_exit >> 8, 255, 'public skills _exec with an empty command returns the exact usage failure status' );
is( $exec_empty_stderr, "Usage: d2 <skill-name>.<command> [args...]\n",
    'public skills _exec with an empty command prints exact usage bytes' );
is( $exec_empty_stdout, '', 'public skills _exec with an empty command keeps stdout exactly empty' );
is( $exec_empty_stderr, $exec_missing_stderr,
    'empty and absent skills _exec command inputs produce byte-identical usage output' );

my $absent_skill = $paths->skill_root('absent-zero-skill');
write_runnable( File::Spec->catfile( $absent_skill, 'cli', 'ordinary' ), q{print "absent-control\n";} );
my $absent_zero = $dispatch->dispatch( 'absent-zero-skill', '0' );
like( $absent_zero->{error} // '', qr/^Command '0' not found in skill 'absent-zero-skill'\./,
    'absent command 0 stays a loud unknown-command refusal' );
my ( $absent_exec_stdout, $absent_exec_stderr, $absent_exec_exit ) = capture {
    system( $^X, '-I', File::Spec->catdir( $repo_root, 'lib' ), $bin, 'skills', '_exec', 'absent-zero-skill', '0' );
};
is( $absent_exec_exit >> 8, 1, 'public skills _exec refuses an absent command 0' );
is( $absent_exec_stdout, '', 'public skills _exec keeps absent-command stdout exactly empty' );
like( $absent_exec_stderr, qr/^Command '0' not found in skill 'absent-zero-skill'\./,
    'public skills _exec prints the absent command-0 refusal' );

my ( $exec_stdout, $exec_stderr, $exec_exit ) = capture {
    system(
        $^X, '-I', File::Spec->catdir( $repo_root, 'blib', 'arch' ),
        '-I', File::Spec->catdir( $repo_root, 'lib' ), '-MDeveloper::Dashboard::PathRegistry',
        '-MDeveloper::Dashboard::SkillDispatcher', '-e',
        'my $p=Developer::Dashboard::PathRegistry->new(home=>$ENV{HOME}); my $d=Developer::Dashboard::SkillDispatcher->new(paths=>$p); $d->exec_command("zero-skill", "0", "exec-arg");',
    );
};
is( $exec_exit >> 8, 0, 'direct exec_command child exits successfully for command 0' );
like( $exec_stdout, qr/^skill-hook-zero$/m, 'direct exec_command child runs anchored hook marker' );
like( $exec_stdout, qr/^skill-zero:exec-arg$/m, 'direct exec_command child runs anchored command marker' );

is( $dispatch->dispatch( 'zero-skill', '' )->{error}, 'Missing command name', 'empty command remains an exact loud refusal' );
is( $dispatch->dispatch( 'zero-skill', undef )->{error}, 'Missing command name', 'undefined command remains an exact loud refusal' );
is( $dispatch->exec_command( 'zero-skill', '' )->{error}, 'Missing command name', 'empty direct-exec command remains an exact loud refusal' );
is( $dispatch->exec_command( 'zero-skill', undef )->{error}, 'Missing command name', 'undefined direct-exec command remains an exact loud refusal' );
is_deeply( $dispatch->execute_hooks( 'zero-skill', '' ), { hooks => {}, result_state => {} }, 'empty hook command remains an exact empty result' );
is_deeply( $dispatch->execute_hooks( 'zero-skill', undef ), { hooks => {}, result_state => {} }, 'undefined hook command remains an exact empty result' );
is_deeply( $dispatch->_execute_hooks_streaming( 'zero-skill', '', [$skill] ), { hooks => {}, result_state => {} },
    'empty streaming-hook command remains an exact empty result' );
is_deeply( $dispatch->_execute_hooks_streaming( 'zero-skill', undef, [$skill] ), { hooks => {}, result_state => {} },
    'undefined streaming-hook command remains an exact empty result' );
is( Developer::Dashboard::CLI::Which::_custom_command_path( paths => $paths, command => '' ), '', 'empty which command remains unresolved' );
is( Developer::Dashboard::CLI::Which::_custom_command_path( paths => $paths, command => undef ), '', 'undefined which command remains unresolved' );
is_deeply( Developer::Dashboard::CLI::Which::_locate_target( paths => $paths, target => '' ), { command => '', hooks => [] }, 'empty which target remains unresolved' );
is_deeply( Developer::Dashboard::CLI::Which::_locate_target( paths => $paths, target => undef ), { command => '', hooks => [] }, 'undefined which target remains unresolved' );
is( $dispatch->command_path( 'zero-skill', '' ), undef, 'empty dispatcher path command remains unresolved' );
is( $dispatch->command_path( 'zero-skill', undef ), undef, 'undefined dispatcher path command remains unresolved' );
is_deeply( [ $dispatch->command_hook_paths( 'zero-skill', '' ) ], [], 'empty dispatcher hook lookup remains empty' );
is_deeply( [ $dispatch->command_hook_paths( 'zero-skill', undef ) ], [], 'undefined dispatcher hook lookup remains empty' );
my $traversal_spec = $dispatch->command_spec( 'zero-skill', '../0' );
my $resolved_skill = abs_path($skill);
ok(
    !$traversal_spec || index( abs_path( $traversal_spec->{cmd_path} ) // '', $resolved_skill . File::Spec->catfile( '', '' ) ) == 0,
    'traversal-shaped command cannot resolve outside its skill root',
);

my $teardown_warning = '';
my $teardown_error = '';
my $teardown_producer = {
    kind => 'cmd',
    in_queue => 'queued input',
    result_channel_files => [ { path => 'fixture-result', temp_path => 'fixture-temp' } ],
};
{
    local *Developer::Dashboard::Runtime::Result::release_channel_files = sub {
        die "synthetic producer result cleanup failure\n";
    };
    local $SIG{__WARN__} = sub { $teardown_warning .= join '', @_ };
    eval { Developer::Dashboard::WebSocket::_close_producer_files($teardown_producer); 1 }
      or $teardown_error = $@;
}
is( $teardown_error, '', 'producer result cleanup failure does not abort producer teardown' );
like( $teardown_warning, qr/Unable to release result channel files: synthetic producer result cleanup failure/,
    'producer result cleanup failure remains visible as a teardown warning' );
is( $teardown_producer->{in_queue}, '', 'producer input queue is cleared after result cleanup failure' );

my $retry_release_count = 0;
my @retry_warnings;
my $retry_producer = {
    kind => 'cmd',
    command => 'synthetic-cleanup-retry',
    identity => 'cleanup-pending',
    pid => 12345,
    file => undef,
    offset => 0,
    partial => '',
    subscribers => {},
    in_queue => '',
    exit_seen_at => Time::HiRes::time() - 10,
    result_channel_files => [ { path => 'retry-result', temp_path => 'retry-temp' } ],
};
my $retry_state = {
    producers => { 'cleanup-pending' => $retry_producer },
    dying => [],
    dirty => 0,
};
{
    local *Developer::Dashboard::Runtime::Result::release_channel_files = sub {
        $retry_release_count++;
        die "synthetic retryable result cleanup failure\n" if $retry_release_count == 1;
        return 1;
    };
    local *Developer::Dashboard::WebSocket::process_exited = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_poll_tail = sub { return () };
    local *Developer::Dashboard::WebSocket::_broadcast = sub { return };
    local *Developer::Dashboard::WebSocket::_capture_command_status = sub { return { exit_code => 0 } };
    local *Developer::Dashboard::WebSocket::_collect_ended_producer = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_detach_all = sub { return };
    local $SIG{__WARN__} = sub { push @retry_warnings, join '', @_ };
    Developer::Dashboard::WebSocket::_tick_command( { idle_seconds => 1 }, $retry_state, $retry_producer );
    ok( !exists $retry_state->{producers}{'cleanup-pending'},
        'ended producer with pending file cleanup leaves its active identity slot' );
    is( scalar @{ $retry_state->{dying} }, 1,
        'ended producer remains retained while file cleanup is pending' );
    ok( @{ $retry_producer->{result_channel_files} },
        'failed release keeps producer-owned file records for retry' );
    Developer::Dashboard::WebSocket::_tick_command( { idle_seconds => 1 }, $retry_state, $retry_producer );
}
is( $retry_release_count, 2, 'producer tick retries failed result-file cleanup' );
is( scalar @{ $retry_state->{dying} }, 0,
    'producer is forgotten after retry releases its result files' );
diag( 'Cleanup retry warnings: ' . join( ' | ', @retry_warnings ) )
  if @retry_warnings != 1;
is( scalar @retry_warnings, 1, 'failed cleanup is reported once before successful retry' );

my $idle_cleanup_calls = 0;
my @idle_cleanup_warnings;
my $idle_cleanup_identity = 'idle-cleanup-replacement';
my $idle_cleanup_producer = {
    kind => 'cmd', command => 'idle-cleanup-replacement', identity => $idle_cleanup_identity,
    pid => 23456, terminating_at => time() - 10, killed => 1,
    termination_targets => {}, subscribers => {}, result_channel_files => [ { path => 'idle-result' } ],
};
my $idle_cleanup_state = {
    producers => { $idle_cleanup_identity => $idle_cleanup_producer }, dying => [], dirty => 0,
};
{
    local *Developer::Dashboard::WebSocket::process_exited = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_collect_ended_producer = sub { return 1 };
    local *Developer::Dashboard::WebSocket::_termination_standing = sub { return 0 };
    local *Developer::Dashboard::Runtime::Result::release_channel_files = sub {
        $idle_cleanup_calls++;
        die "synthetic idle result cleanup failure\n" if $idle_cleanup_calls == 1;
        return 1;
    };
    local $SIG{__WARN__} = sub { push @idle_cleanup_warnings, join '', @_ };
    Developer::Dashboard::WebSocket::_reap_idle( { idle_seconds => 1 }, $idle_cleanup_state );
    ok( !exists $idle_cleanup_state->{producers}{$idle_cleanup_identity},
        'idle producer with failed file cleanup releases its active identity slot' );
    is( scalar @{ $idle_cleanup_state->{dying} }, 1,
        'idle producer stays in the dying list while result-file cleanup is pending' );
    ok( $idle_cleanup_producer->{files_cleanup_pending},
        'idle producer records pending result-file cleanup for the next tick' );
    my $replacement_producer = {
        kind => 'cmd', identity => $idle_cleanup_identity, subscribers => {},
    };
    $idle_cleanup_state->{producers}{$idle_cleanup_identity} = $replacement_producer;
    Developer::Dashboard::WebSocket::_tick_command( { idle_seconds => 1 }, $idle_cleanup_state,
        $idle_cleanup_producer );
    is( $idle_cleanup_state->{producers}{$idle_cleanup_identity}, $replacement_producer,
        'old producer cleanup retry does not remove a replacement under the same identity' );
}
is( $idle_cleanup_calls, 2, 'idle producer cleanup is retried after replacement' );
is( scalar @{ $idle_cleanup_state->{dying} }, 0,
    'idle producer leaves the dying list after cleanup retry succeeds' );
is( scalar @idle_cleanup_warnings, 1,
    'idle cleanup failure is reported once before the retry succeeds' );

my $replace_cleanup_calls = 0;
my @replace_cleanup_warnings;
my $replace_cleanup_identity = 'replacement-cleanup';
my $replace_cleanup_old = {
    kind => 'cmd', command => 'old-command', identity => $replace_cleanup_identity,
    subscribers => {}, termination_targets => {}, result_channel_files => [ { path => 'old-result' } ],
};
my $replace_cleanup_new = {
    kind => 'cmd', command => 'new-command', identity => $replace_cleanup_identity,
    subscribers => {},
};
my $replace_cleanup_state = {
    producers => { $replace_cleanup_identity => $replace_cleanup_new }, dying => [], dirty => 0,
};
{
    local *Developer::Dashboard::WebSocket::_table_snapshot = sub { return ( [], [], 0 ) };
    local *Developer::Dashboard::WebSocket::_termination_term_step = sub { return 1 };
    local *Developer::Dashboard::Runtime::Result::release_channel_files = sub {
        $replace_cleanup_calls++;
        die "synthetic replacement result cleanup failure\n" if $replace_cleanup_calls == 1;
        return 1;
    };
    local $SIG{__WARN__} = sub { push @replace_cleanup_warnings, join '', @_ };
    Developer::Dashboard::WebSocket::_replace_id_run(
        $replace_cleanup_state, $replace_cleanup_old, $replace_cleanup_new );
    is( $replace_cleanup_state->{producers}{$replace_cleanup_identity}, $replace_cleanup_new,
        'replacement keeps the new producer in the active identity slot after old cleanup fails' );
    is( scalar @{ $replace_cleanup_state->{dying} }, 1,
        'replacement retains the old producer for a result-file cleanup retry' );
    Developer::Dashboard::WebSocket::_tick_command( { idle_seconds => 1 }, $replace_cleanup_state,
        $replace_cleanup_old );
}
is( $replace_cleanup_calls, 2, 'replaced producer retries result-file cleanup on its next tick' );
is( scalar @{ $replace_cleanup_state->{dying} }, 0,
    'replaced producer leaves the dying list after cleanup retry succeeds' );
is( $replace_cleanup_state->{producers}{$replace_cleanup_identity}, $replace_cleanup_new,
    'replaced producer cleanup cannot remove the new active producer' );
is( scalar @replace_cleanup_warnings, 1,
    'replacement cleanup failure is reported once before the retry succeeds' );

my $shutdown_cleanup_producer = {
    kind => 'cmd', identity => 'shutdown-cleanup-pending', result_channel_files => [ { path => 'shutdown-result' } ],
};
my $shutdown_cleanup_state = {
    producers => { 'shutdown-cleanup-pending' => $shutdown_cleanup_producer },
    dying => [], clients => {},
};
my $shutdown_cleanup_failures;
{
    local *Developer::Dashboard::WebSocket::_terminate_with_escalation = sub { return () };
    local *Developer::Dashboard::WebSocket::_close_producer_files = sub { return 0 };
    local *Developer::Dashboard::WebSocket::_publish_registry = sub { return 1 };
    $shutdown_cleanup_failures = Developer::Dashboard::WebSocket::_teardown_serving_state(
        { stop_failure => 0 }, $shutdown_cleanup_state );
}
like( join( "\n", @{$shutdown_cleanup_failures} ), qr/result channel file cleanup remains pending/,
    'shutdown reports false result-file cleanup instead of swallowing it' );
ok( exists $shutdown_cleanup_state->{producers}{'shutdown-cleanup-pending'},
    'shutdown retains producer ownership when result-file cleanup fails' );

my $close_failure_path = File::Spec->catfile( $state, 'close-failure-result.tmp' );
open my $close_failure_path_fh, '>', $close_failure_path
  or die "Unable to create result close-failure fixture $close_failure_path: $!";
close $close_failure_path_fh or die "Unable to close result close-failure fixture: $!";
my $close_failure_handle = tie *Issue766CloseFailureFH, 'Issue766::CloseFailureHandle';
my $close_failure_files = [ {
    handle => \*Issue766CloseFailureFH,
    path => $close_failure_path,
    temp_path => $close_failure_path,
} ];
my $close_failure_error = '';
eval { Developer::Dashboard::Runtime::Result::release_channel_files($close_failure_files); 1 }
  or $close_failure_error = $@;
like( $close_failure_error, qr/Unable to close result file handle/,
    'result handle close failure remains visible' );
ok( !defined $close_failure_files->[0]{handle},
    'failed close is not retained for an invalid repeated close' );
ok( !-e $close_failure_path, 'result tempfile unlink is attempted after its close fails' );
my $close_retry_error = '';
eval { Developer::Dashboard::Runtime::Result::release_channel_files($close_failure_files); 1 }
  or $close_retry_error = $@;
is( $close_retry_error, '', 'remaining result cleanup can complete after the close failure is reported' );
is( $close_failure_handle->{close_count}, 1,
    'result cleanup does not retry close on the already closed handle' );
undef $close_failure_handle;
untie *Issue766CloseFailureFH;

{
    local %ENV = %ENV;
    local $Developer::Dashboard::Runtime::Result::CHANNEL_USE_NAMED_PATH = 1;
    is(
        Developer::Dashboard::Runtime::Result::set_current(
            { 'cleanup-probe' => { stdout => ( 'x' x 70000 ), stderr => '', exit_code => 0 } }
        ),
        'file',
        'cleanup failure fixture creates a named result tempfile',
    );
    my $cleanup_probe_path = $ENV{RESULT_FILE};
    my $cleanup_probe_calls = 0;
    my $cleanup_probe_error = '';
    {
        local *Developer::Dashboard::Runtime::Result::_unlink_channel_tempfile = sub {
            $cleanup_probe_calls++;
            die "synthetic result tempfile unlink failure\n";
        };
        eval { Developer::Dashboard::Runtime::Result::clear_current(); 1 }
          or $cleanup_probe_error = $@;
    }
    like( $cleanup_probe_error, qr/synthetic result tempfile unlink failure/,
        'real tempfile cleanup failure stays visible to the caller' );
    is( $cleanup_probe_calls, 1, 'result tempfile cleanup was attempted once' );
    my $cleanup_replacement_mode = '';
    my $cleanup_replacement_error = '';
    eval {
        $cleanup_replacement_mode = Developer::Dashboard::Runtime::Result::set_current(
            { replacement => { stdout => 'next', stderr => '', exit_code => 0 } }
        );
        1;
    } or $cleanup_replacement_error = $@;
    is( $cleanup_replacement_error, '',
        'failed tempfile cleanup does not wedge later result-channel updates' );
    is( $cleanup_replacement_mode, 'inline',
        'a later inline result can replace a channel after cleanup failure' );
    unlink $cleanup_probe_path or die "Unable to remove cleanup probe tempfile $cleanup_probe_path: $!";
}

ok( !$dispatch->command_spec( 'zero-skill', '' ), 'empty command does not resolve' );
ok( !$dispatch->command_spec( 'zero-skill', undef ), 'undefined command does not resolve' );

done_testing();

{
    package Issue766::CloseFailureHandle;
    sub TIEHANDLE { return bless { close_count => 0 }, shift }
    sub CLOSE {
        my ($self) = @_;
        $self->{close_count}++;
        return 0 if $self->{close_count} == 1;
        return 1;
    }
}

__END__

=pod

=head1 NAME

t/1279-issue766-command-zero.t - pin command name 0 across dashboard command roads

=head1 DESCRIPTION

This test pins issue 766's command-identity contract. It builds isolated
installed-skill and top-level command fixtures in a temporary dashboard home,
then checks that the exact name C<0> survives dispatch, hook lookup, path
resolution, suggestion, completion, which, nested command lookup, and the
public C<d2> switchboard. Marker output proves that each command and hook road
actually ran. It also keeps ordinary, nested, private-helper, bare-skill
initializer, empty, undefined, and missing-command controls separate.

The public traversal case C<d2 ../outside-command> is pinned at both command
and per-command hook resolution. The command and its sibling hook directory
must stay outside the public CLI root. The skill-root traversal case is tested
separately. WebSocket coverage checks the command and its matching hook marker
for both command C<0> and an ordinary control. Further WebSocket regressions pin
same-identity queue ordering, producer-slot ownership, held unsubscribe cleanup,
lossless filesystem-path bytes, and bounded private-file worker requests.
Its route-level replacement case also proves a repeated pending request stays
behind an intervening queued replacement. Oversized request refusal must remove
the already-created output and result files, and immediate TERM collection must
refuse every connected queued client before releasing the producer. Hook-result
output and result tempfile allocation failures must refuse the request and
remove the output file; a completed hook result for a retired producer must not
start its command and its identity stays reserved until descendants stop.

Run this ticket-specific test from the repository root with:

  prove -Iblib/arch -lv t/1279-issue766-command-zero.t

=head1 PURPOSE

Perl treats the string C<0> as false in boolean context. A command name is a
defined string identity, so the test distinguishes C<0> from an absent or
empty name and exercises each supported route without changing other command
semantics.

=head1 WHEN TO RUN

Run this focused test when changing public command identity checks, skill
dispatch, command hooks, command suggestions, shell completion, C<d2 which>,
or the WebSocket skill-command producer. It is a ticket-specific regression
test and does not replace the broader project test suite.

=head1 USES

The test uses temporary dashboard home and state roots, writes small executable
Perl command and hook fixtures, invokes the public C<d2> switchboard in child
processes, and calls the dispatcher and WebSocket producer directly where the
public surface would not identify an individual internal seat. It uses
C<Capture::Tiny>, C<Test::More>, and the project's own path, skill, and runtime
modules. No external service or persistent user configuration is required.

=head1 FIXTURE LAYOUT

The test writes C<~/.developer-dashboard/skills/zero-skill/cli/0> and its
C<0.d> hook, a nested C<foo/skills/bar/cli/0> command, and the top-level
C<~/.developer-dashboard/cli/0> command with its C<0.d> hook. It adds an
ordinary command and a C<cli/__init__> self-script to pin adjacent behavior.
The private built-in helper path is checked under C<cli/dd>. All fixture files
live under temporary directories which are removed at test teardown.

=head1 EXAMPLES

  prove -Iblib/arch -lv t/1279-issue766-command-zero.t
  perl -Ilib t/1279-issue766-command-zero.t

=head1 MAINTENANCE

When command identity validation changes, keep the marker checks separate for
dispatch, hook discovery, nested lookup, and the public switchboard. Do not
replace them with substring checks that could pass when a different command
or hook printed the marker. Preserve the public traversal refusal and WebSocket
hook marker checks alongside the ordinary command controls. Keep request-file
mode, size and cleanup checks aligned with the worker's launch and teardown.
Keep routing assertions at the subscription entry point so duplicate pending
requests cannot bypass intervening replacements, and retain the immediate
cancellation case where TERM collects the worker in the first idle-reap pass.
Keep the direct pending-producer join separate from a terminating identity
that must queue behind a different active replacement.
Keep the file-backed result test in named-path mode so it proves channel clear
unlinks the owned tempfile, not only that a descriptor alias stops resolving.
Keep the live-producer result ownership case separate: a second command
preflight must not remove the first command's file-backed result, and producer
teardown must remove it after the command no longer needs it.
Keep the injected unlink failure case separate so cleanup errors stay visible
while a later result-channel update remains usable. Keep the producer teardown
failure case pinning its explicit warning and queue cleanup. Keep the
finalization failure case proving the ended identity is free while the producer
record remains retained until a later result-file cleanup retry succeeds. Keep
the idle-termination and replacement retry cases separate, prove shutdown does
not swallow a false cleanup result, and ensure a handle whose close fails is
not closed a second time while its tempfile cleanup remains retryable.

=cut
