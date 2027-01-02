on 'configure' => sub {
    requires 'File::ShareDir::Install';
};

requires 'perl', '5.40.0';
requires 'Filter::Simple';
requires 'JSON::XS', '4.05';
requires 'YAML::XS', '0.903.0';
requires 'TOML::Parser';
requires 'Capture::Tiny', '0.24';
requires 'Getopt::Long';
requires 'Digest::MD5', '2.25';
requires 'Crypt::URandom', '0.55';
requires 'Digest::SHA', '5.96';
requires 'String::Compare::ConstantTime', '0.321';
requires 'Archive::Tar', '3.10';
requires 'Archive::Zip', '1.61';
requires 'MIME::Base64';
requires 'Compress::Raw::Zlib', '2.220';
requires 'IO::Compress::Gzip', '2.220';
requires 'IO::Uncompress::Gunzip', '2.220';
requires 'Cpanel::JSON::XS', '4.80';
requires 'Dancer2', '2.3.0';
requires 'Plack', '1.0057';
requires 'Pod::Text', '6.1.1';
requires 'YAML', '1.30';
requires 'Socket', '2.041';
requires 'Starman', '0.4019';
requires 'Storable', '3.41';
requires 'HTML::Parser', '3.84';
requires 'HTTP::Date', '6.08';
requires 'HTTP::Parser::XS', '0.18';
requires 'HTTP::Tiny', '0.096';
requires 'HTTP::Request';
requires 'LWP::Protocol::https', '6.07';
requires 'LWP::UserAgent', '6.83';
requires 'Net::Cmd', '3.17';
# Prevent historical and 2026-10 CA-bundle vulnerability resolutions.
requires 'Mozilla::CA', '20261020';
requires 'Template', '3.103';
requires 'URI', '5.36';
requires 'URI::Escape', '5.36';
requires 'XML::Parser', '2.48';
# Issue 628: the Windows link-count and reparse checks read through
# these at runtime, so a production Windows install must carry them;
# off MSWin32 neither is ever asked for.
requires 'Win32::API' if $^O eq 'MSWin32';
requires 'Win32API::File' if $^O eq 'MSWin32';
# Issue 872: Web::Server compiles IO::Socket::SSL unconditionally,
# and the macOS watcher backend reads Mac::FSEvents on darwin.
requires 'IO::Socket::SSL';
requires 'Mac::FSEvents' if $^O eq 'darwin';

on 'test' => sub {
    # Windows development installs retain an optional coverage dependency.
    # Windows CI explicitly installs Devel::Cover and fails if unavailable.
    # This keeps the production dependency tree independent of instrumentation.
    requires 'Devel::Cover' if $^O ne 'MSWin32';
    requires 'Win32::API' if $^O eq 'MSWin32';    # issue 580 held-handle pins
    # R647: the channel type pins (t/1019) exercise a live database
    # handle crossing a channel, so DBI and DBD::SQLite are test
    # requirements, not optional develop recommendations.
    requires 'DBI';
    requires 'DBD::SQLite';
    # Issue 872: t/1316 loads the cpanfile through this module
    # unconditionally, so a clean install must declare it.
    requires 'Module::CPANfile';
    requires 'Test::Harness', '3.48';
    requires 'TAP::Harness::Env', '3.29';
    requires 'CPAN::Audit';
};

on 'develop' => sub {
    # script/sync-wiki converts the POD to the GitHub Wiki pages, and
    # t/1166-wiki-sync.t pins that sync; neither ships in the product.
    recommends 'Pod::Markdown';
    recommends 'DBI';
    recommends 'DBD::SQLite';
    recommends 'DBD::mysql';
    recommends 'DBD::Pg';
    recommends 'DBD::ODBC';
    recommends 'DBD::Oracle';
};
