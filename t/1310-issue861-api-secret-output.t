# Issue 861 pins: the API registry outputs stop printing the
# stored secret digest, and auth add-user output distinguishes
# create from replace. Ryan's ruling on the ticket (comment
# 8280800333, 1 Jan 2027) seats defect 3 in full and defect 1b
# narrowed: the rotation replace stays sanctioned, the silence
# is the defect. Defects 1a and 2 are gone on master and are
# not pinned here.
#
# Defect 3 surfaces, all rendered by CLI::API: d2 api ls in
# json and table shapes, the add mutation output in json and
# table shapes, and the rm mutation output when it renders the
# standing entry (route removal, json and table). The stored
# secret is the SHA-256 digest of the raw secret; no output
# may carry the digest or the raw secret, and the json entry
# carries no secret field at all. Storage is untouched: the
# internal registry still holds the digest, which is what
# makes this an output-only fix. Help.pm line 20 today
# documents the leak as a warning ("list JSON includes the
# stored secret digest, so do not paste it anywhere"); the
# corrected help text must not carry that claim or warning.
#
# Every negative cell is fenced by a positive control on its
# own surface (Sana's pin attack, FAULT 1, 1 Jan 2027): the
# add table, ls --key json, rm json and rm table surfaces each
# assert they still render their contract - key named, routes
# and change flag reported - so a fix that silences a surface
# instead of redacting it fails the control, not passes.
#
# Defect 1b narrowed: two add-user runs under one name (create,
# then the ruled rotation replace) must produce distinguishable
# output, and the replace output must carry a replace signal
# (a word from replace / rotate / exists / update / already /
# renew). The exact signal word is the implementer's choice;
# these pins judge distinguishability and the presence of a
# signal, not one spelling. The replace still succeeds, the
# stored hash still changes, the new password verifies and
# the old one is refused: the rotation road stands.

# Defect 1b, corrupt road (added after the hostile pass on
# PR 885): the add-user pre-read get_user is unguarded, so a
# standing record that cannot be read or decoded makes the
# add die before any write instead of replacing the record.
# A third block below stages corrupt records (undecodable
# bytes, an unreadable file) and judges the replace.
#
use strict;
use warnings;

use Capture::Tiny qw(capture);
use Cwd qw(getcwd);
use Digest::SHA qw(sha256_hex);
use File::Spec;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use IO::Select ();
use IPC::Open3 qw(open3);
use JSON::XS ();
use Symbol qw(gensym);
use Test::More tests => 43;

use lib "$Bin/lib";
use lib "$Bin/../lib";
use lib "$Bin/../blib/lib";
use lib "$Bin/../blib/arch";

use Developer::Dashboard::Auth;
use Developer::Dashboard::CLI::API;
use Developer::Dashboard::CLI::Help ();
use Developer::Dashboard::Config;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::PathRegistry;

my $REPO = File::Spec->rel2abs( File::Spec->catdir( $Bin, '..' ) );
my $JSON = JSON::XS->new->allow_nonref->canonical;

my $orig_cwd = getcwd();

# run_api(@argv)
# Runs one d2 api command in-process, capturing its output.
# Input: raw command argument list.
# Output: (exit_code, captured_stdout, captured_stderr).
sub run_api {
    my (@argv) = @_;
    my ( $out, $err, $exit ) = capture {
        Developer::Dashboard::CLI::API::run_api_command( args => \@argv );
    };
    return ( $exit, $out, $err );
}

# run_d2_cmd_stdin($stdin, @args)
# run_d2 feeding bytes to the command's standard input: the
# issue 673 --password-stdin road, where the password never
# stands on the command line. Modelled on t/1180's
# run_d2_cmd_stdin: bounded at 30 seconds, raw stdin bytes.
# Input: stdin bytes, then command arguments.
# Output: list of ( combined output, exit code ).
sub run_d2_cmd_stdin {
    my ( $stdin, @args ) = @_;
    my ( $in, $out );
    my $err = gensym;
    my $pid = open3( $in, $out, $err, $^X,
        '-I' . File::Spec->catdir( $REPO, 'lib' ),
        File::Spec->catfile( $REPO, 'bin', 'd2' ), @args );
    binmode $in;
    binmode $out;
    binmode $err;
    print {$in} $stdin;
    close $in;
    my %buf = ( fileno($out) => '', fileno($err) => '' );
    my $sel       = IO::Select->new( $out, $err );
    my $deadline  = time() + 30;
    my $timed_out = 0;
    while ( $sel->count ) {
        if ( time() > $deadline ) { $timed_out = 1; kill 9, $pid; last; }
        for my $fh ( $sel->can_read(0.2) ) {
            my $chunk = '';
            my $n     = sysread( $fh, $chunk, 4096 );
            if ( !defined $n || $n == 0 ) { $sel->remove($fh); next; }
            $buf{ fileno($fh) } .= $chunk;
        }
    }
    waitpid( $pid, 0 );
    my $status = $?;
    die "d2 command timed out\n" if $timed_out;
    return ( $buf{ fileno($out) } . $buf{ fileno($err) }, $status >> 8 );
}

# internal_registry()
# Builds the config exactly the way CLI::API builds it and
# returns the effective API registry the web layer reads.
# Input: none (uses the current hermetic HOME and cwd).
# Output: registry hash reference.
sub internal_registry {
    my $home  = $ENV{HOME} || '';
    my $paths = Developer::Dashboard::PathRegistry->new(
        home            => $home,
        workspace_roots => [ grep { -d } map { "$home/$_" } qw(projects src work) ],
        project_roots   => [ grep { -d } map { "$home/$_" } qw(projects src work) ],
    );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    return Developer::Dashboard::Config->new( files => $files, paths => $paths )
      ->api_registry;
}

# clean_of($text, $digest, $raw)
# True when a text carries neither the stored digest nor the
# raw secret it was derived from.
# Input: output text, digest string, raw secret string.
# Output: boolean.
sub clean_of {
    my ( $text, $digest, $raw ) = @_;
    return index( $text, $digest ) < 0 && index( $text, $raw ) < 0;
}

# =====================================================================
# Defect 3: d2 api outputs. One hermetic HOME, the t/83 shape:
# the deepest layer under the cwd is the writable api.json.
# =====================================================================
{
    my $home = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $home;
    chdir $home or die "Unable to chdir to $home: $!";

    my $raw    = 'raw-secret-861';
    my $digest = sha256_hex($raw);

    my ( $seed_exit, $add_table_out ) =
      run_api( 'add', '--key', 'ci861', '--secret', $raw, '--route', '/ajax/health' );
    is( $seed_exit, 0, 'premise: api add seeds the key and exits 0' );

    my $stored = internal_registry();
    is( ( $stored->{ci861} || {} )->{secret} || '', $digest,
        'premise: the internal registry stores the SHA-256 digest of the raw secret' );

    ok( clean_of( $add_table_out, $digest, $raw ),
        '(3) the add table output prints neither the stored digest nor the raw secret' )
      or diag("add table output: $add_table_out");

    ok( $add_table_out =~ /ci861/ && $add_table_out =~ m{/ajax/health},
        'control: the add table output still names the key and its route' )
      or diag("add table output: $add_table_out");

    my $raw2    = 'second-secret-861';
    my $digest2 = sha256_hex($raw2);
    my ( undef, $add_json_out ) =
      run_api( 'add', '--key', 'ci862', '--secret', $raw2, '-o', 'json' );
    ok( clean_of( $add_json_out, $digest2, $raw2 ),
        '(3) the add json output prints neither the stored digest nor the raw secret' )
      or diag("add json output: $add_json_out");

    my ( undef, $ls_json ) = run_api( 'ls', '-o', 'json' );
    ok( clean_of( $ls_json, $digest, $raw ),
        '(3) the ls json output prints neither the stored digest nor the raw secret' )
      or diag("ls json output: $ls_json");

    my $ls_payload = $JSON->decode($ls_json);
    my $ls_entry   = ( $ls_payload->{api} || {} )->{ci861} || {};
    ok( !exists $ls_entry->{secret},
        '(3) the ls json entry for the key carries no secret field' )
      or diag("ls json entry: $ls_json");

    my ( undef, $ls_table ) = run_api('ls');
    ok( clean_of( $ls_table, $digest, $raw ),
        '(3) the ls table output prints neither the stored digest nor the raw secret' )
      or diag("ls table output: $ls_table");

    my ( undef, $ls_key_json ) = run_api( 'ls', '--key', 'ci861', '-o', 'json' );
    ok( clean_of( $ls_key_json, $digest, $raw ),
        '(3) the ls --key json output prints neither the stored digest nor the raw secret' )
      or diag("ls --key json output: $ls_key_json");

    my $ls_key_payload = eval { $JSON->decode($ls_key_json) } || {};
    my $ls_key_entry   = ( $ls_key_payload->{api} || {} )->{ci861} || {};
    ok( $ls_key_json =~ /ci861/
          && ( $ls_key_entry->{ajax} || [] )->[0] eq '/ajax/health',
        'control: the ls --key json output still names ci861 and its route' )
      or diag("ls --key json output: $ls_key_json");

    run_api( 'add', '--key', 'ci863', '--secret', $raw, '--route', '/ajax/one', '--route', '/ajax/two' );
    my ( undef, $rm_json ) = run_api( 'rm', '--key', 'ci863', '--route', '/ajax/one', '-o', 'json' );
    ok( clean_of( $rm_json, $digest, $raw ),
        '(3) the rm json mutation output prints neither the stored digest nor the raw secret' )
      or diag("rm json output: $rm_json");

    my $rm_payload = eval { $JSON->decode($rm_json) } || {};
    my $rm_entry   = ( $rm_payload->{api} || {} )->{ci863} || {};
    my @rm_left    = @{ $rm_entry->{ajax} || [] };
    ok( ( $rm_payload->{key} || '' ) eq 'ci863'
          && ( $rm_payload->{changed} || 0 ) == 1
          && grep( { $_ eq '/ajax/two' } @rm_left )
          && !grep( { $_ eq '/ajax/one' } @rm_left ),
        'control: the rm json output still names the key, reports changed=1 and lists the remaining route' )
      or diag("rm json output: $rm_json");

    run_api( 'add', '--key', 'ci864', '--secret', $raw, '--route', '/ajax/one', '--route', '/ajax/two' );
    my ( undef, $rm_table ) = run_api( 'rm', '--key', 'ci864', '--route', '/ajax/one' );
    ok( clean_of( $rm_table, $digest, $raw ),
        '(3) the rm table mutation output prints neither the stored digest nor the raw secret' )
      or diag("rm table output: $rm_table");

    ok( $rm_table =~ /ci864/ && $rm_table =~ m{/ajax/two} && $rm_table !~ m{/ajax/one},
        'control: the rm table output still names the key and the remaining route' )
      or diag("rm table output: $rm_table");

    ok( ( $ls_entry->{ajax} || [] )->[0] eq '/ajax/health' && $ls_json =~ /ci861/,
        'control: ls json still names the key and its route' )
      or diag("ls json output: $ls_json");
    ok( $ls_table =~ /ci861/ && $ls_table =~ m{/ajax/health},
        'control: ls table still names the key and its route' )
      or diag("ls table output: $ls_table");

    my $add_payload = $JSON->decode($add_json_out);
    ok( ( $add_payload->{changed} || 0 ) == 1 && ( $add_payload->{key} || '' ) eq 'ci862',
        'control: the add json output still reports the change and names the key' )
      or diag("add json output: $add_json_out");

    my $after = internal_registry();
    is( ( $after->{ci861} || {} )->{secret} || '', $digest,
        'control: the internal registry still holds the digest after every output (storage untouched)' );
}

# =====================================================================
# Defect 3, Help.pm: the corrected line.
# =====================================================================
{
    my $help = Developer::Dashboard::CLI::Help::help_text('api');
    ok( $help =~ /d2 api/ && $help =~ /api ls/,
        'premise: the api help text renders and documents d2 api ls' )
      or diag("api help: $help");
    ok( $help !~ /includes the stored secret digest/,
        '(3) the api help text no longer claims list JSON includes the stored secret digest' )
      or diag("api help: $help");
    ok( $help !~ /do not paste it anywhere/,
        '(3) the api help text no longer carries the do-not-paste leak warning' )
      or diag("api help: $help");
}

# =====================================================================
# Defect 1b narrowed: add-user create versus replace, through
# the real bin/d2 in a second hermetic HOME (the t/1180 shape).
# =====================================================================
{

    # run_d2(@args)
    # Runs the real d2 CLI as a subprocess against this HOME.
    # Input: d2 argument list.
    # Output: (combined_output, exit_code).
    my $run_d2 = sub {
        my (@args) = @_;
        my $status;
        my ( $stdout, $stderr ) = capture {
            $status = system $^X, '-I' . File::Spec->catdir( $REPO, 'lib' ),
              File::Spec->catfile( $REPO, 'bin', 'd2' ), @args;
        };
        return ( $stdout . $stderr, defined $status ? $status >> 8 : -1 );
    };

    # run_d2_stdin($stdin, @args) - run_d2 feeding standard
    # input: the issue 673 --password-stdin road in this HOME.
    # Output: list of ( combined output, exit code ).
    my $run_d2_stdin = sub {
        my ( $stdin, @args ) = @_;
        return run_d2_cmd_stdin( $stdin, @args );
    };

    my $home = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $home;
    chdir $home or die "Unable to chdir to $home: $!";

    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $auth  = Developer::Dashboard::Auth->new( files => $files, paths => $paths );

    my ( $create_out, $create_exit ) = $run_d2_stdin->( "first-pass-861\n", 'auth', 'add-user', 'op861', '--password-stdin' );
    ok( $create_exit == 0 && $create_out =~ /"username"\s*:\s*"op861"/,
        'premise: the first add-user creates the user, exits 0 and names it' )
      or diag("exit $create_exit, output: $create_out");

    my $record = $auth->get_user('op861') || {};
    ok( length( $record->{salt} || '' ) >= 32 && length( $record->{password_hash} || '' ) >= 32,
        'premise: the stored record really holds a salt and a password hash' );
    my $hash_before = $record->{password_hash} || '';

    my ( $replace_out, $replace_exit ) = $run_d2_stdin->( "second-pass-861\n", 'auth', 'add-user', 'op861', '--password-stdin' );
    is( $replace_exit, 0,
        'control: the second add-user under the same name still exits 0 (rotation replace sanctioned)' )
      or diag("exit $replace_exit, output: $replace_out");

    ok( $replace_out ne $create_out,
        '(1b) the replace output differs from the create output' )
      or diag("create: $create_out / replace: $replace_out");

    my $signal = qr/replac|rotat|exist|updat|already|renew/i;
    ok( $replace_out =~ $signal,
        '(1b) the replace output carries a replace signal' )
      or diag("replace output: $replace_out");
    ok( $create_out !~ $signal,
        'control: the create output carries no replace signal' )
      or diag("create output: $create_out");

    my $after = $auth->get_user('op861') || {};
    ok( ( $after->{password_hash} || '' ) ne '' && ( $after->{password_hash} || '' ) ne $hash_before,
        'control: the stored password hash changed under the replace' );
    ok( $auth->verify_user( username => 'op861', password => 'second-pass-861' )
          && !$auth->verify_user( username => 'op861', password => 'first-pass-861' ),
        'control: the new password verifies and the old password is refused' );

    my $leaks = sub {
        my ($output) = @_;
        return 1 if $output =~ /"salt"|"password_hash"/;
        for my $rec ( $record, $after ) {
            for my $field (qw(salt password_hash)) {
                my $value = $rec->{$field} || '';
                return 1 if $value ne '' && index( $output, $value ) >= 0;
            }
        }
        return 0;
    };
    ok( !$leaks->($create_out) && !$leaks->($replace_out),
        'control: neither add-user output prints a salt or a password hash, value or field' );
}

# =====================================================================
# Defect 1b, corrupt road: the add-user pre-read in
# _dashboard-core calls get_user with no guard, and get_user
# dies on a standing record it cannot judge, read or decode
# (Gitar's premise on PR 885, judged standing in June's record
# 861-gitar-premise.md; Ryan's ruling seats the guard and this
# pin). Re-adding a user whose record is corrupt must replace
# the record, not die before any write. Two corrupt shapes are
# staged: a record whose bytes do not decode, and a record
# file that cannot be opened. The concurrent timing road
# stays a recorded residual on the ticket, unpinned: the
# signal there has no seam a pin could judge.
# =====================================================================
{

    # run_d2(@args) - same shape as the defect 1b block above.
    my $run_d2 = sub {
        my (@args) = @_;
        my $status;
        my ( $stdout, $stderr ) = capture {
            $status = system $^X, '-I' . File::Spec->catdir( $REPO, 'lib' ),
              File::Spec->catfile( $REPO, 'bin', 'd2' ), @args;
        };
        return ( $stdout . $stderr, defined $status ? $status >> 8 : -1 );
    };

    # run_d2_stdin($stdin, @args) - run_d2 feeding standard
    # input: the issue 673 --password-stdin road in this HOME.
    # Output: list of ( combined output, exit code ).
    my $run_d2_stdin = sub {
        my ( $stdin, @args ) = @_;
        return run_d2_cmd_stdin( $stdin, @args );
    };

    my $home = tempdir( CLEANUP => 1 );
    local $ENV{HOME} = $home;
    chdir $home or die "Unable to chdir to $home: $!";

    my $paths = Developer::Dashboard::PathRegistry->new( home => $home );
    my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
    my $auth  = Developer::Dashboard::Auth->new( files => $files, paths => $paths );

    my $signal = qr/replac|rotat|exist|updat|already|renew/i;

    my $users_root = $paths->users_root;
    if ( !-d $users_root ) {
        require File::Path;
        File::Path::make_path($users_root);
    }

    # record_file($name): the on-disk record path for a simple
    # alphanumeric name (the _user_file safe-name shape).
    my $record_file = sub {
        my ($name) = @_;
        return File::Spec->catfile( $users_root, "$name.json" );
    };

    my $write_bytes = sub {
        my ( $file, $bytes ) = @_;
        open my $fh, '>:raw', $file or die "Unable to write $file: $!";
        print $fh $bytes or die "Unable to write $file: $!";
        close $fh or die "Unable to close $file: $!";
    };

    my $read_bytes = sub {
        my ($file) = @_;
        open my $fh, '<:raw', $file or return undef;
        local $/;
        my $content = scalar <$fh>;
        close $fh;
        return $content;
    };

    # load_user($name): get_user under an eval guard, so a
    # corrupt record fails the cell that judges it instead of
    # killing this file. Output: (error string, user or undef).
    my $load_user = sub {
        my ($name) = @_;
        my $user  = eval { $auth->get_user($name) };
        my $error = $@ || '';
        return ( $error, $user );
    };

    # --- Shape 1: a standing record whose bytes do not decode ---
    my $corrupt =
      '{"username":"cor861","salt":"c0ffee","password_hash":"abc123';
    my $cor_file = $record_file->('cor861');
    $write_bytes->( $cor_file, $corrupt );

    my $stood = $read_bytes->($cor_file);
    ok( defined $stood && $stood eq $corrupt,
        'premise: the corrupt record file stands at the cor861 record path with the fixture bytes' );

    my ( $pre_err, $pre_user ) = $load_user->('cor861');
    ok( $pre_err ne '' && !defined $pre_user,
        'premise: get_user on the corrupt cor861 record dies (the unguarded pre-read road)' )
      or diag("get_user error: $pre_err");

    my ( $cor_out, $cor_exit ) =
      $run_d2_stdin->( "fresh-pass-861\n", 'auth', 'add-user', 'cor861', '--password-stdin' );
    is( $cor_exit, 0,
        '(1b corrupt) add-user over a corrupt record exits 0 instead of dying pre-write' )
      or diag("exit $cor_exit, output: $cor_out");
    ok( $cor_out =~ $signal,
        '(1b corrupt) the add-user output over a corrupt record carries the replace signal' )
      or diag("output: $cor_out");

    my ( $post_err, $post_user ) = $load_user->('cor861');
    $post_user ||= {};
    ok( $post_err eq ''
          && length( $post_user->{salt} || '' ) >= 32
          && length( $post_user->{password_hash} || '' ) >= 32
          && $auth->verify_user( username => 'cor861', password => 'fresh-pass-861' ),
        '(1b corrupt) the stored record afterwards is healthy: it decodes, holds a fresh salt and hash, and the new password verifies' )
      or diag("get_user error: $post_err");
    ok( ( $post_user->{salt} || '' ) ne ''
          && $cor_out !~ /"salt"|"password_hash"/
          && index( $cor_out, $post_user->{salt} ) < 0
          && index( $cor_out, $post_user->{password_hash} ) < 0,
        '(1b corrupt) the replace output prints no salt or password hash, field or value' )
      or diag("output: $cor_out");

    # --- Shape 2: a standing record file that cannot be opened ---
    # Root guard (Gitar point (d) on PR 889): root reads through
    # chmod 0000, so on a root-run leg the unreadable road is
    # never staged and these cells would judge an ordinary
    # healthy-record replace. When the shape cannot be staged -
    # the run is root, the chmod fails, or the file stays
    # readable after it - the four cells skip by name instead
    # of greening on an unstaged road.
    my ( $unr_create_out, $unr_create_exit ) =
      $run_d2_stdin->( "first-pass-unr\n", 'auth', 'add-user', 'unr861', '--password-stdin' );
    my $unr_file     = $record_file->('unr861');
    my $unr_chmod_ok = chmod 0000, $unr_file;
    my $unr_skip     = '';
    if ( $> == 0 ) {
        $unr_skip = 'running as root (euid 0): root reads through chmod 0000';
    }
    elsif ( !$unr_chmod_ok ) {
        $unr_skip = "chmod 0000 on the staged record file failed: $!";
    }
    elsif ( -r $unr_file ) {
        $unr_skip = 'the staged record file stays readable after chmod 0000';
    }
  SKIP: {
        skip "unreadable-record shape not staged: $unr_skip", 4
          if $unr_skip;

        my ( $unr_err, $unr_user ) = $load_user->('unr861');
        ok( $unr_create_exit == 0 && -f $unr_file && $unr_err ne '' && !defined $unr_user,
            'premise: a standing record made unreadable makes get_user die (the unreadable shape of the same road)' )
          or diag("create exit $unr_create_exit, get_user error: $unr_err");

        my ( $unr_out, $unr_exit ) =
          $run_d2_stdin->( "second-pass-unr\n", 'auth', 'add-user', 'unr861', '--password-stdin' );
        is( $unr_exit, 0,
            '(1b corrupt) add-user over an unreadable record exits 0 instead of dying pre-write' )
          or diag("exit $unr_exit, output: $unr_out");
        ok( $unr_out =~ $signal,
            '(1b corrupt) the add-user output over an unreadable record carries the replace signal' )
          or diag("output: $unr_out");

        my ( $unr_post_err, $unr_post ) = $load_user->('unr861');
        $unr_post ||= {};
        ok( $unr_post_err eq ''
              && length( $unr_post->{salt} || '' ) >= 32
              && length( $unr_post->{password_hash} || '' ) >= 32
              && $auth->verify_user( username => 'unr861', password => 'second-pass-unr' )
              && !$auth->verify_user( username => 'unr861', password => 'first-pass-unr' ),
            '(1b corrupt) the record stored over the unreadable one is healthy: the new password verifies and the old one is refused' )
          or diag("get_user error: $unr_post_err");
    }

    # --- Control: a corrupt record under a different name ---
    my $other =
      '{"username":"other861","salt":"beef","password_hash":"cafe';
    $write_bytes->( $record_file->('other861'), $other );
    my ( $fresh_out, $fresh_exit ) =
      $run_d2_stdin->( "fresh-pass-ctrl\n", 'auth', 'add-user', 'fresh861', '--password-stdin' );
    ok( $fresh_exit == 0
          && $fresh_out =~ /"username"\s*:\s*"fresh861"/
          && $fresh_out !~ $signal,
        'control: a corrupt record under a different name does not block or falsify a fresh create' )
      or diag("exit $fresh_exit, output: $fresh_out");
    my $other_after = $read_bytes->( $record_file->('other861') );
    ok( defined $other_after && $other_after eq $other,
        'control: the other name corrupt record is left byte-identical by the fresh create' );

    # --- Control: a healthy record in the same HOME ---
    my ( $snd_create, $snd_create_exit ) =
      $run_d2_stdin->( "first-pass-snd\n", 'auth', 'add-user', 'sound861', '--password-stdin' );
    my ( $snd_replace, $snd_replace_exit ) =
      $run_d2_stdin->( "second-pass-snd\n", 'auth', 'add-user', 'sound861', '--password-stdin' );
    ok( $snd_create_exit == 0
          && $snd_replace_exit == 0
          && $snd_create !~ $signal
          && $snd_replace =~ $signal,
        'control: a healthy record in the same HOME still creates without a signal and replaces with one' )
      or diag("create: $snd_create / replace: $snd_replace");
}

chdir $orig_cwd;

__END__

=head1 NAME

t/1310-issue861-api-secret-output.t - pins for issue 861 defects 3 and narrowed 1b

=head1 PURPOSE

Pin the two seated halves of issue 861: no d2 api output (list
json or table, add or rm mutation output) prints the stored
secret digest or the raw secret, the list json entry carries
no secret field, the api help text stops documenting the leak
as a warning, and auth add-user output distinguishes create
from replace while the ruled rotation replace itself stands.

=head1 WHY IT EXISTS

The stored API secret digest is the credential the web layer
checks; printing it in list and mutation output hands it to
anyone who can read a terminal scrollback or a pasted log, and
Help.pm taught operators to treat that as normal. The silent
add-user overwrite is the same class of harm on the auth side:
a script rotating a password and an operator creating an
account could not tell from the output which of the two had
just happened. Without pins both could drift back with no
test naming them.

The corrupt-road block pins the add-user pre-read: a standing
record that cannot be read or decoded must be replaced by the
add, with the replace signal printed, not kill the command
before any write. At head a668be3e those seven cells fail:
both staged corrupt shapes die in get_user before add_user
runs, so no replace happens at all.

=head1 WHEN TO USE

Run this file when CLI::API output rendering, the CLI::Help
api entry, or the auth add-user output in _dashboard-core
changes.

=head1 HOW TO USE

Run it with prove from the repository root, with the built
library on the include path:

  prove -Ilib -Iblib/lib -Iblib/arch t/1310-issue861-api-secret-output.t

It drives CLI::API in-process in one hermetic HOME (the t/83
shape) and the real bin/d2 in a second hermetic HOME (the
t/1180 shape). No network, no Jenkins.

=head1 WHAT USES IT

The prove suite runs this file with the rest of t/, beside
t/83 (CLI::API coverage) and t/1180 (session revocation),
whose no-leak guards for the auth user surfaces stand
unchanged.

=head1 EXAMPLES

Master at c337db07c873 fails exactly the twelve defect cells:
the six api output cells, the rm pair, the two help cells and
the two 1b distinguishability cells; every premise and control
passes. A fix that only redacts the list json still fails the
table, add and rm cells; a fix that refuses the second
add-user fails the rotation controls.

=cut
