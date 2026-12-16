use strict;
use warnings;
use Test::More;
use FindBin ();

# ---------------------------------------------------------------------------
# Construction-read helpers, in the t/1136 and t/1145 shape: the fallback
# branch of dd_proc_table_sv compiles only on platforms no team leg runs,
# so its behaviour is pinned by reading the native source. The extraction
# premise is asserted as its own tests, and every matcher judges code with
# comments stripped.
# ---------------------------------------------------------------------------

my $header_path = "$FindBin::Bin/../xlib/GoRoutineProcessNative.h";
my $header = do {
    open my $fh, '<', $header_path or die "cannot read $header_path: $!";
    local $/;
    <$fh>;
};
ok( defined $header && length $header, 'premise: the GoRoutineProcessNative header is read' );

# Extract the whole dd_proc_table_sv body by brace counting from its
# opening brace, so the slice is the function and nothing else.
my $fn;
if ( defined $header && $header =~ /static SV \*dd_proc_table_sv\(pTHX\) \{/g ) {
    my $start = $-[0];
    my $rest  = substr( $header, $start );
    my $depth = 0;
    my $opened = 0;
    for my $i ( 0 .. length($rest) - 1 ) {
        my $ch = substr( $rest, $i, 1 );
        $depth++ if $ch eq '{';
        $depth-- if $ch eq '}';
        $opened = 1 if $depth > 0;
        if ( $opened && $depth == 0 ) { $fn = substr( $rest, 0, $i + 1 ); last; }
    }
}
ok( defined $fn, 'premise: dd_proc_table_sv is extracted whole by brace counting' );
ok( defined $fn && $fn =~ /#if defined\(__linux__\) \|\| defined\(__APPLE__\)/ && $fn =~ /#else/,
    'premise: the extracted function carries its platform branch and its fallback' );
ok( defined $fn && $fn =~ /hv_store\(table, "table_absent"/,
    'premise: the extracted function stores table_absent' );

sub code_only {
    my ($text) = @_;
    return '' if !defined $text;
    $text =~ s{/\*.*?\*/}{}gs;
    $text =~ s{//[^\n]*}{}g;
    return $text;
}
my $fn_code = code_only($fn);

my ($pre)      = $fn_code =~ /^(.*?)\n#if defined/s;
my ($branch)   = $fn_code =~ /#if defined\(__linux__\) \|\| defined\(__APPLE__\)(.*?)\n#else/s;
my ($fallback) = $fn_code =~ /#else(.*?)\n#endif/s;

# The collect-success block inside the platform branch, brace-counted from
# the dd_proc_collect call, so pin 2 judges where the assignment stands,
# not merely that it exists.
my $collect_block = '';
if ( defined $branch && $branch =~ /if \(dd_proc_collect\(&rows, &count\)\) \{/g ) {
    my $rest  = substr( $branch, $-[0] );
    my $depth = 0;
    my $opened = 0;
    for my $i ( 0 .. length($rest) - 1 ) {
        my $ch = substr( $rest, $i, 1 );
        $depth++ if $ch eq '{';
        $depth-- if $ch eq '}';
        $opened = 1 if $depth > 0;
        if ( $opened && $depth == 0 ) { $collect_block = substr( $rest, 0, $i + 1 ); last; }
    }
}

# --- The demand: red at master ---------------------------------------------

ok( defined $fallback && $fallback !~ /absent\s*=/,
    'the fallback branch assigns nothing to absent: the table it collected nothing for stays absent' );

my @absent_zero = $fn_code =~ /absent\s*=\s*0/g;
ok( @absent_zero == 1 && $collect_block =~ /absent\s*=\s*0/,
    'the only absent = 0 in the function stands inside the collect-success block' );

# --- The standing plumbing: green at master --------------------------------

ok( defined $pre && $pre =~ /int absent = 1;/,
    'absent is initialised to 1 ahead of the platform branch' );
ok( $fn_code =~ /hv_store\(table, "rows", 4, newRV_noinc\(\(SV \*\)rows_av\)/,
    'the rows array is stored on the returned table' );
ok( $fn_code =~ /hv_store\(table, "table_absent", 12, newSViv\(absent\)/,
    'table_absent is stored from the absent variable the branches set' );
ok( defined $branch && $branch =~ /dd_proc_collect\(&rows, &count\)/ && $branch =~ /av_push\(rows_av/,
    'the Linux and Apple branch collects through dd_proc_collect and pushes one row per process' );
ok( defined $branch && $branch =~ /defined\(_WIN32\)/,
    'issue 448: the collecting branch names _WIN32 alongside linux and darwin, so Windows collects through the same branch and the fallback serves only platforms with no collector' );

# --- Live behaviour on a collecting platform --------------------------------
# Green at master and required green at the fix head: the platforms that
# collect must not move. The fallback executes live on no collecting leg,
# so it is construction-pinned above, by the design of the ticket.

SKIP: {
    skip 'live pins judge a collecting platform', 2
      if $^O ne 'linux' && $^O ne 'darwin';
    my $loaded = eval {
        require Developer::Dashboard::GoRoutine;
        1;
    };
    skip 'the XS bundle is not built in this checkout', 2 if !$loaded;

    my $table = eval { Developer::Dashboard::GoRoutine::process_table() };
    is( ( $table && !$table->{table_absent} ) ? 1 : 0, 1,
        'live: the collected table reports no absence' );
    my ($own) = $table ? grep { $_->{pid} == $$ } @{ $table->{rows} || [] } : ();
    ok( $own && defined $own->{start_token} && $own->{start_token} ne '',
        'live: the collected table carries this process with its start token' );
}

done_testing();

__END__

=head1 NAME

t/1150-issue442-process-table-fallback-absent.t - pins for issue 442: the process-table builder's fallback branch leaves the table absent

=head1 PURPOSE

Holds dd_proc_table_sv in xlib/GoRoutineProcessNative.h to the rule its
consumers already state: a platform that collected nothing reports its
table absent. The fallback branch (neither Linux nor Apple) must assign
nothing to absent, and the function's only absent = 0 must stand inside
the collect-success block, evidenced by a construction read of the
header, with the collecting platforms pinned unchanged in live runs.

=head1 WHY IT EXISTS

The builder initialises absent to 1 and clears it on the Linux and Apple
branch only when the collection succeeds, but its fallback branch then
set absent to 0 unconditionally, with an empty rows array. Both Perl
consumers of the table read that shape - a present table with no rows -
as authority that a process is gone, where their own stated fallback
rule is that an absent table sends them to per-process checks instead.
A live process on a fallback platform therefore read as gone. No current
platform reaches the branch, which is why the defect stood latent until
a reviewer read the builder.

=head1 WHEN TO USE

Run it when xlib/GoRoutineProcessNative.h changes, above all anywhere
near dd_proc_table_sv or the platform branches inside it, and when the
consumers' table_absent handling is under review. The construction pins
run on any leg; the live pins run where the XS bundle is built on Linux
or macOS.

=head1 HOW TO USE

Run it with prove from the repository root:

  prove -l -b t/1150-issue442-process-table-fallback-absent.t

The construction pins read xlib/GoRoutineProcessNative.h relative to the
test file, extract dd_proc_table_sv whole by brace counting (the
extraction premises are asserted first), strip C comments, and judge the
fallback segment, the collect-success block and the whole function
separately, so neither comment text nor a second assignment elsewhere
can satisfy them.

=head1 WHAT USES IT

Nothing in the product loads this file; it is a test. It reads
xlib/GoRoutineProcessNative.h and, for its live pins,
Developer::Dashboard::GoRoutine's process_table on collecting platforms
where the bundle is built.

=head1 EXAMPLES

At the master the ticket was raised from, the two demand pins fail and
every other pin passes:

  not ok - the fallback branch assigns nothing to absent: the table it collected nothing for stays absent
  not ok - the only absent = 0 in the function stands inside the collect-success block

Once the fallback's unconditional assignment is removed, the whole file
passes, with the live pins green throughout on collecting platforms.

=cut
