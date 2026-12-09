# This Makefile is for the Developer::Dashboard extension to perl.
#
# It was generated automatically by MakeMaker version
# 7.70 (Revision: 77000) from the contents of
# Makefile.PL. Don't edit this file, edit Makefile.PL instead.
#
#       ANY CHANGES MADE HERE WILL BE LOST!
#
#   MakeMaker ARGV: ()
#

#   MakeMaker Parameters:

#     ABSTRACT => q[Project-neutral local developer dashboard runtime]
#     AUTHOR => [q[Developer Dashboard Contributors]]
#     BUILD_REQUIRES => {  }
#     CCFLAGS => q[-D_REENTRANT -D_GNU_SOURCE -DDEBIAN -fwrapv -fno-strict-aliasing -pipe -I/usr/local/include -D_LARGEFILE_SOURCE -D_FILE_OFFSET_BITS=64 -pthread]
#     CONFIGURE_REQUIRES => { ExtUtils::MakeMaker=>q[0], File::ShareDir::Install=>q[0] }
#     EXE_FILES => [q[bin/d2]]
#     INC => q[-Ixlib]
#     LIBS => [q[-ldl]]
#     LICENSE => q[mit]
#     META_MERGE => { prereqs=>{ runtime=>{ recommends=>{  } } }, resources=>{ bugtracker=>{ web=>q[https://github.mf/manif3station/developer-dashboard/issues] }, homepage=>q[https://github.mf/manif3station/developer-dashboard], repository=>{ type=>q[git], url=>q[git@github.mf:manif3station/developer-dashboard.git], web=>q[https://github.mf/manif3station/developer-dashboard] } } }
#     MIN_PERL_VERSION => q[5.040005]
#     NAME => q[Developer::Dashboard]
#     OBJECT => q[xlib/HtmlEscape$(OBJ_EXT)]
#     PREREQ_PM => { Archive::Tar=>q[3.10], Archive::Zip=>q[1.61], Capture::Tiny=>q[0.24], Compress::Raw::Zlib=>q[2.220], Cpanel::JSON::XS=>q[4.80], Crypt::URandom=>q[0.55], Cwd=>q[0], Dancer2=>q[v2.3.0], Devel::Cover=>q[0], Digest::MD5=>q[2.25], Digest::SHA=>q[5.96], File::Basename=>q[0], File::Find=>q[0], File::Path=>q[0], File::Spec=>q[0], File::Temp=>q[0], Filter::Simple=>q[0], Getopt::Long=>q[0], HTML::Parser=>q[3.84], HTTP::Date=>q[6.08], HTTP::Parser::XS=>q[0.18], HTTP::Request=>q[0], HTTP::Tiny=>q[0.096], IO::Compress::Gzip=>q[2.220], IO::Uncompress::Gunzip=>q[2.220], JSON::XS=>q[4.05], LWP::Protocol::https=>q[6.07], LWP::UserAgent=>q[6.83], MIME::Base64=>q[0], Mozilla::CA=>q[20261020], Net::Cmd=>q[3.17], POSIX=>q[0], Plack=>q[1.0057], Pod::Text=>q[v6.1.1], Socket=>q[2.041], Starman=>q[0.4019], Storable=>q[3.41], String::Compare::ConstantTime=>q[0.321], TOML::Parser=>q[0], Template=>q[3.103], Test::Harness=>q[3.48], Time::HiRes=>q[0], URI=>q[5.36], URI::Escape=>q[5.36], XML::Parser=>q[2.48], YAML=>q[1.30], YAML::XS=>q[v0.903.0], strict=>q[0], warnings=>q[0] }
#     TEST_REQUIRES => { Devel::Cover=>q[0], Test::Harness=>q[3.48] }
#     VERSION_FROM => q[lib/Developer/Dashboard/Version.pm]
#     XS => { xlib/HtmlEscape.xs=>q[xlib/HtmlEscape.c] }
#     depend => { xlib/HtmlEscape$(OBJ_EXT)=>q[xlib/GoRoutineEvent.h xlib/GoRoutineEngine.h xlib/SystemMenuNative.h], xlib/HtmlEscape.c=>q[xlib/GoRoutine012.xs xlib/GoRoutineProcess.xs xlib/GoRoutineEvent.h xlib/GoRoutineEngine.h xlib/GoRoutineProcessNative.h xlib/Native.xs xlib/SystemMenu.xs xlib/SystemMenuNative.h] }

# --- MakeMaker post_initialize section:


# --- MakeMaker const_config section:

# These definitions are from config.sh (via /usr/lib/x86_64-linux-gnu/perl-base/Config.pm).
# They may have been overridden via Makefile.PL or on the command line.
AR = ar
CC = x86_64-linux-gnu-gcc
CCCDLFLAGS = -fPIC
CCDLFLAGS = -Wl,-E
CPPRUN = x86_64-linux-gnu-gcc  -E
DLEXT = so
DLSRC = dl_dlopen.xs
EXE_EXT = 
FULL_AR = /usr/bin/ar
LD = x86_64-linux-gnu-gcc
LDDLFLAGS = -shared -L/usr/local/lib -fstack-protector-strong
LDFLAGS =  -fstack-protector-strong -L/usr/local/lib
LIBC = /lib/x86_64-linux-gnu/libc.so.6
LIB_EXT = .a
OBJ_EXT = .o
OSNAME = linux
OSVERS = 6.1.0
RANLIB = :
SITELIBEXP = /usr/local/share/perl/5.38.2
SITEARCHEXP = /usr/local/lib/x86_64-linux-gnu/perl/5.38.2
SO = so
VENDORARCHEXP = /usr/lib/x86_64-linux-gnu/perl5/5.38
VENDORLIBEXP = /usr/share/perl5


# --- MakeMaker constants section:
AR_STATIC_ARGS = cr
DIRFILESEP = /
DFSEP = $(DIRFILESEP)
NAME = Developer::Dashboard
NAME_SYM = Developer_Dashboard
VERSION = 6.41
VERSION_MACRO = VERSION
VERSION_SYM = 6_41
DEFINE_VERSION = -D$(VERSION_MACRO)=\"$(VERSION)\"
XS_VERSION = 6.41
XS_VERSION_MACRO = XS_VERSION
XS_DEFINE_VERSION = -D$(XS_VERSION_MACRO)=\"$(XS_VERSION)\"
INST_ARCHLIB = blib/arch
INST_SCRIPT = blib/script
INST_BIN = blib/bin
INST_LIB = blib/lib
INST_MAN1DIR = blib/man1
INST_MAN3DIR = blib/man3
MAN1EXT = 1p
MAN3EXT = 3pm
MAN1SECTION = 1
MAN3SECTION = 3
INSTALLDIRS = site
DESTDIR = 
PREFIX = $(SITEPREFIX)
PERLPREFIX = /usr
SITEPREFIX = /usr/local
VENDORPREFIX = /usr
INSTALLPRIVLIB = /usr/share/perl/5.38
DESTINSTALLPRIVLIB = $(DESTDIR)$(INSTALLPRIVLIB)
INSTALLSITELIB = /usr/local/share/perl/5.38.2
DESTINSTALLSITELIB = $(DESTDIR)$(INSTALLSITELIB)
INSTALLVENDORLIB = /usr/share/perl5
DESTINSTALLVENDORLIB = $(DESTDIR)$(INSTALLVENDORLIB)
INSTALLARCHLIB = /usr/lib/x86_64-linux-gnu/perl/5.38
DESTINSTALLARCHLIB = $(DESTDIR)$(INSTALLARCHLIB)
INSTALLSITEARCH = /usr/local/lib/x86_64-linux-gnu/perl/5.38.2
DESTINSTALLSITEARCH = $(DESTDIR)$(INSTALLSITEARCH)
INSTALLVENDORARCH = /usr/lib/x86_64-linux-gnu/perl5/5.38
DESTINSTALLVENDORARCH = $(DESTDIR)$(INSTALLVENDORARCH)
INSTALLBIN = /usr/bin
DESTINSTALLBIN = $(DESTDIR)$(INSTALLBIN)
INSTALLSITEBIN = /usr/local/bin
DESTINSTALLSITEBIN = $(DESTDIR)$(INSTALLSITEBIN)
INSTALLVENDORBIN = /usr/bin
DESTINSTALLVENDORBIN = $(DESTDIR)$(INSTALLVENDORBIN)
INSTALLSCRIPT = /usr/bin
DESTINSTALLSCRIPT = $(DESTDIR)$(INSTALLSCRIPT)
INSTALLSITESCRIPT = /usr/local/bin
DESTINSTALLSITESCRIPT = $(DESTDIR)$(INSTALLSITESCRIPT)
INSTALLVENDORSCRIPT = /usr/bin
DESTINSTALLVENDORSCRIPT = $(DESTDIR)$(INSTALLVENDORSCRIPT)
INSTALLMAN1DIR = /usr/share/man/man1
DESTINSTALLMAN1DIR = $(DESTDIR)$(INSTALLMAN1DIR)
INSTALLSITEMAN1DIR = /usr/local/man/man1
DESTINSTALLSITEMAN1DIR = $(DESTDIR)$(INSTALLSITEMAN1DIR)
INSTALLVENDORMAN1DIR = /usr/share/man/man1
DESTINSTALLVENDORMAN1DIR = $(DESTDIR)$(INSTALLVENDORMAN1DIR)
INSTALLMAN3DIR = /usr/share/man/man3
DESTINSTALLMAN3DIR = $(DESTDIR)$(INSTALLMAN3DIR)
INSTALLSITEMAN3DIR = /usr/local/man/man3
DESTINSTALLSITEMAN3DIR = $(DESTDIR)$(INSTALLSITEMAN3DIR)
INSTALLVENDORMAN3DIR = /usr/share/man/man3
DESTINSTALLVENDORMAN3DIR = $(DESTDIR)$(INSTALLVENDORMAN3DIR)
PERL_LIB = /usr/share/perl/5.38
PERL_ARCHLIB = /usr/lib/x86_64-linux-gnu/perl/5.38
PERL_ARCHLIBDEP = /usr/lib/x86_64-linux-gnu/perl/5.38
LIBPERL_A = libperl.a
FIRST_MAKEFILE = Makefile
MAKEFILE_OLD = Makefile.old
MAKE_APERL_FILE = Makefile.aperl
PERLMAINCC = $(CC)
PERL_INC = /usr/lib/x86_64-linux-gnu/perl/5.38/CORE
PERL_INCDEP = /usr/lib/x86_64-linux-gnu/perl/5.38/CORE
PERL = "/usr/bin/perl"
FULLPERL = "/usr/bin/perl"
ABSPERL = $(PERL)
PERLRUN = $(PERL)
FULLPERLRUN = $(FULLPERL)
ABSPERLRUN = $(ABSPERL)
PERLRUNINST = $(PERLRUN) "-I$(INST_ARCHLIB)" "-I$(INST_LIB)"
FULLPERLRUNINST = $(FULLPERLRUN) "-I$(INST_ARCHLIB)" "-I$(INST_LIB)"
ABSPERLRUNINST = $(ABSPERLRUN) "-I$(INST_ARCHLIB)" "-I$(INST_LIB)"
PERL_CORE = 0
PERM_DIR = 755
PERM_RW = 644
PERM_RWX = 755

MAKEMAKER   = /usr/share/perl/5.38/ExtUtils/MakeMaker.pm
MM_VERSION  = 7.70
MM_REVISION = 77000

# FULLEXT = Pathname for extension directory (eg Foo/Bar/Oracle).
# BASEEXT = Basename part of FULLEXT. May be just equal FULLEXT. (eg Oracle)
# PARENT_NAME = NAME without BASEEXT and no trailing :: (eg Foo::Bar)
# DLBASE  = Basename part of dynamic library. May be just equal BASEEXT.
MAKE = make
FULLEXT = Developer/Dashboard
BASEEXT = Dashboard
PARENT_NAME = Developer
DLBASE = $(BASEEXT)
VERSION_FROM = lib/Developer/Dashboard/Version.pm
INC = -Ixlib
OBJECT = xlib/HtmlEscape$(OBJ_EXT)
LDFROM = $(OBJECT)
LINKTYPE = dynamic
BOOTDEP = 

# Handy lists of source code files:
XS_FILES = xlib/HtmlEscape.xs
C_FILES  = xlib/HtmlEscape.c
O_FILES  = xlib/HtmlEscape.o
H_FILES  = 
MAN1PODS = bin/d2
MAN3PODS = CONTRIBUTING.pod \
	SECURITY.pod \
	lib/Developer/Dashboard.pm \
	lib/Developer/Dashboard/ActionRunner.pm \
	lib/Developer/Dashboard/Auth.pm \
	lib/Developer/Dashboard/CLI/API.pm \
	lib/Developer/Dashboard/CLI/Ask.pm \
	lib/Developer/Dashboard/CLI/Complete.pm \
	lib/Developer/Dashboard/CLI/Files.pm \
	lib/Developer/Dashboard/CLI/Help.pm \
	lib/Developer/Dashboard/CLI/OpenFile.pm \
	lib/Developer/Dashboard/CLI/OpenFileChooser.pm \
	lib/Developer/Dashboard/CLI/OpenFileGrep.pm \
	lib/Developer/Dashboard/CLI/OpenFileJavaSource.pm \
	lib/Developer/Dashboard/CLI/OpenFileRg.pm \
	lib/Developer/Dashboard/CLI/OpenFileUtil.pm \
	lib/Developer/Dashboard/CLI/Paths.pm \
	lib/Developer/Dashboard/CLI/Progress.pm \
	lib/Developer/Dashboard/CLI/Query.pm \
	lib/Developer/Dashboard/CLI/RuntimeControl.pm \
	lib/Developer/Dashboard/CLI/SeededPages.pm \
	lib/Developer/Dashboard/CLI/Skills.pm \
	lib/Developer/Dashboard/CLI/Source.pm \
	lib/Developer/Dashboard/CLI/Suggest.pm \
	lib/Developer/Dashboard/CLI/TableHelpers.pm \
	lib/Developer/Dashboard/CLI/Ticket.pm \
	lib/Developer/Dashboard/CLI/Upgrade.pm \
	lib/Developer/Dashboard/CLI/Which.pm \
	lib/Developer/Dashboard/Codec.pm \
	lib/Developer/Dashboard/Collector.pm \
	lib/Developer/Dashboard/CollectorRunner.pm \
	lib/Developer/Dashboard/CommandRunner.pm \
	lib/Developer/Dashboard/Config.pm \
	lib/Developer/Dashboard/CronSchedule.pm \
	lib/Developer/Dashboard/Crypto/PBKDF2.pm \
	lib/Developer/Dashboard/DataHelper.pm \
	lib/Developer/Dashboard/DirEntries.pm \
	lib/Developer/Dashboard/DockerCompose.pm \
	lib/Developer/Dashboard/Doctor.pm \
	lib/Developer/Dashboard/EnvAudit.pm \
	lib/Developer/Dashboard/EnvInclude.pm \
	lib/Developer/Dashboard/EnvLoader.pm \
	lib/Developer/Dashboard/File.pm \
	lib/Developer/Dashboard/FileRegistry.pm \
	lib/Developer/Dashboard/FileSlurp.pm \
	lib/Developer/Dashboard/Folder.pm \
	lib/Developer/Dashboard/GoRoutine.pm \
	lib/Developer/Dashboard/Guide/Access.pod \
	lib/Developer/Dashboard/Guide/Collectors.pod \
	lib/Developer/Dashboard/Guide/Docker.pod \
	lib/Developer/Dashboard/Guide/Embedding.pod \
	lib/Developer/Dashboard/Guide/EnvFiles.pod \
	lib/Developer/Dashboard/Guide/FAQ.pod \
	lib/Developer/Dashboard/Guide/Features.pod \
	lib/Developer/Dashboard/Guide/Maintainer.pod \
	lib/Developer/Dashboard/Guide/Namespacing.pod \
	lib/Developer/Dashboard/Guide/Pages.pod \
	lib/Developer/Dashboard/Guide/Prompt.pod \
	lib/Developer/Dashboard/Guide/Runtime.pod \
	lib/Developer/Dashboard/Guide/Skills.pod \
	lib/Developer/Dashboard/Guide/WebSocket.pod \
	lib/Developer/Dashboard/Handle.pm \
	lib/Developer/Dashboard/Housekeeper.pm \
	lib/Developer/Dashboard/HtmlEscape.pm \
	lib/Developer/Dashboard/IndicatorStore.pm \
	lib/Developer/Dashboard/IndicatorStore/Watch.pm \
	lib/Developer/Dashboard/InternalCLI.pm \
	lib/Developer/Dashboard/IsoTimestamp.pm \
	lib/Developer/Dashboard/JSON.pm \
	lib/Developer/Dashboard/PageDocument.pm \
	lib/Developer/Dashboard/PageResolver.pm \
	lib/Developer/Dashboard/PageRuntime.pm \
	lib/Developer/Dashboard/PageRuntime/StreamHandle.pm \
	lib/Developer/Dashboard/PageStore.pm \
	lib/Developer/Dashboard/PathIdentity.pm \
	lib/Developer/Dashboard/PathRegistry.pm \
	lib/Developer/Dashboard/PathsRegistryArg.pm \
	lib/Developer/Dashboard/PerlEnv.pm \
	lib/Developer/Dashboard/Platform.pm \
	lib/Developer/Dashboard/ProcessSupervision.pm \
	lib/Developer/Dashboard/Prompt.pm \
	lib/Developer/Dashboard/Runtime/Result.pm \
	lib/Developer/Dashboard/RuntimeManager.pm \
	lib/Developer/Dashboard/SKILLS.pm \
	lib/Developer/Dashboard/SeedSync.pm \
	lib/Developer/Dashboard/SessionStore.pm \
	lib/Developer/Dashboard/SkillDispatcher.pm \
	lib/Developer/Dashboard/SkillManager.pm \
	lib/Developer/Dashboard/StreamDrain.pm \
	lib/Developer/Dashboard/System/Menu.pm \
	lib/Developer/Dashboard/SystemMenu.pm \
	lib/Developer/Dashboard/SystemMenu/Runner.pm \
	lib/Developer/Dashboard/TextUtils.pm \
	lib/Developer/Dashboard/TimeUtils.pm \
	lib/Developer/Dashboard/UpdateManager.pm \
	lib/Developer/Dashboard/Version.pm \
	lib/Developer/Dashboard/Web/App.pm \
	lib/Developer/Dashboard/Web/DancerApp.pm \
	lib/Developer/Dashboard/Web/Server.pm \
	lib/Developer/Dashboard/Web/Server/Daemon.pm \
	lib/Developer/Dashboard/WebSocket.pm \
	lib/Developer/Dashboard/Zipper.pm

# Where is the Config information that we are using/depend on
CONFIGDEP = $(PERL_ARCHLIBDEP)$(DFSEP)Config.pm $(PERL_INCDEP)$(DFSEP)config.h

# Where to build things
INST_LIBDIR      = $(INST_LIB)/Developer
INST_ARCHLIBDIR  = $(INST_ARCHLIB)/Developer

INST_AUTODIR     = $(INST_LIB)/auto/$(FULLEXT)
INST_ARCHAUTODIR = $(INST_ARCHLIB)/auto/$(FULLEXT)

INST_STATIC      = $(INST_ARCHAUTODIR)/$(BASEEXT)$(LIB_EXT)
INST_DYNAMIC     = $(INST_ARCHAUTODIR)/$(DLBASE).$(DLEXT)
INST_BOOT        = $(INST_ARCHAUTODIR)/$(BASEEXT).bs

# Extra linker info
EXPORT_LIST        = 
PERL_ARCHIVE       = 
PERL_ARCHIVEDEP    = 
PERL_ARCHIVE_AFTER = 


TO_INST_PM = CONTRIBUTING.pod \
	SECURITY.pod \
	lib/Developer/Dashboard.pm \
	lib/Developer/Dashboard/ActionRunner.pm \
	lib/Developer/Dashboard/Auth.pm \
	lib/Developer/Dashboard/CLI/API.pm \
	lib/Developer/Dashboard/CLI/Ask.pm \
	lib/Developer/Dashboard/CLI/Complete.pm \
	lib/Developer/Dashboard/CLI/Files.pm \
	lib/Developer/Dashboard/CLI/Help.pm \
	lib/Developer/Dashboard/CLI/OpenFile.pm \
	lib/Developer/Dashboard/CLI/OpenFileChooser.pm \
	lib/Developer/Dashboard/CLI/OpenFileGrep.pm \
	lib/Developer/Dashboard/CLI/OpenFileJavaSource.pm \
	lib/Developer/Dashboard/CLI/OpenFileRg.pm \
	lib/Developer/Dashboard/CLI/OpenFileUtil.pm \
	lib/Developer/Dashboard/CLI/Paths.pm \
	lib/Developer/Dashboard/CLI/Progress.pm \
	lib/Developer/Dashboard/CLI/Query.pm \
	lib/Developer/Dashboard/CLI/RuntimeControl.pm \
	lib/Developer/Dashboard/CLI/SeededPages.pm \
	lib/Developer/Dashboard/CLI/Skills.pm \
	lib/Developer/Dashboard/CLI/Source.pm \
	lib/Developer/Dashboard/CLI/Suggest.pm \
	lib/Developer/Dashboard/CLI/TableHelpers.pm \
	lib/Developer/Dashboard/CLI/Ticket.pm \
	lib/Developer/Dashboard/CLI/Upgrade.pm \
	lib/Developer/Dashboard/CLI/Which.pm \
	lib/Developer/Dashboard/Codec.pm \
	lib/Developer/Dashboard/Collector.pm \
	lib/Developer/Dashboard/CollectorRunner.pm \
	lib/Developer/Dashboard/CommandRunner.pm \
	lib/Developer/Dashboard/Config.pm \
	lib/Developer/Dashboard/CronSchedule.pm \
	lib/Developer/Dashboard/Crypto/PBKDF2.pm \
	lib/Developer/Dashboard/DataHelper.pm \
	lib/Developer/Dashboard/DirEntries.pm \
	lib/Developer/Dashboard/DockerCompose.pm \
	lib/Developer/Dashboard/Doctor.pm \
	lib/Developer/Dashboard/EnvAudit.pm \
	lib/Developer/Dashboard/EnvInclude.pm \
	lib/Developer/Dashboard/EnvLoader.pm \
	lib/Developer/Dashboard/File.pm \
	lib/Developer/Dashboard/FileRegistry.pm \
	lib/Developer/Dashboard/FileSlurp.pm \
	lib/Developer/Dashboard/Folder.pm \
	lib/Developer/Dashboard/GoRoutine.pm \
	lib/Developer/Dashboard/Guide/Access.pod \
	lib/Developer/Dashboard/Guide/Collectors.pod \
	lib/Developer/Dashboard/Guide/Docker.pod \
	lib/Developer/Dashboard/Guide/Embedding.pod \
	lib/Developer/Dashboard/Guide/EnvFiles.pod \
	lib/Developer/Dashboard/Guide/FAQ.pod \
	lib/Developer/Dashboard/Guide/Features.pod \
	lib/Developer/Dashboard/Guide/Maintainer.pod \
	lib/Developer/Dashboard/Guide/Namespacing.pod \
	lib/Developer/Dashboard/Guide/Pages.pod \
	lib/Developer/Dashboard/Guide/Prompt.pod \
	lib/Developer/Dashboard/Guide/Runtime.pod \
	lib/Developer/Dashboard/Guide/Skills.pod \
	lib/Developer/Dashboard/Guide/WebSocket.pod \
	lib/Developer/Dashboard/Handle.pm \
	lib/Developer/Dashboard/Housekeeper.pm \
	lib/Developer/Dashboard/HtmlEscape.pm \
	lib/Developer/Dashboard/IndicatorStore.pm \
	lib/Developer/Dashboard/IndicatorStore/Watch.pm \
	lib/Developer/Dashboard/InternalCLI.pm \
	lib/Developer/Dashboard/IsoTimestamp.pm \
	lib/Developer/Dashboard/JSON.pm \
	lib/Developer/Dashboard/PageDocument.pm \
	lib/Developer/Dashboard/PageResolver.pm \
	lib/Developer/Dashboard/PageRuntime.pm \
	lib/Developer/Dashboard/PageRuntime/StreamHandle.pm \
	lib/Developer/Dashboard/PageStore.pm \
	lib/Developer/Dashboard/PathIdentity.pm \
	lib/Developer/Dashboard/PathRegistry.pm \
	lib/Developer/Dashboard/PathsRegistryArg.pm \
	lib/Developer/Dashboard/PerlEnv.pm \
	lib/Developer/Dashboard/Platform.pm \
	lib/Developer/Dashboard/ProcessSupervision.pm \
	lib/Developer/Dashboard/Prompt.pm \
	lib/Developer/Dashboard/Runtime/Result.pm \
	lib/Developer/Dashboard/RuntimeManager.pm \
	lib/Developer/Dashboard/SKILLS.pm \
	lib/Developer/Dashboard/SeedSync.pm \
	lib/Developer/Dashboard/SessionStore.pm \
	lib/Developer/Dashboard/SkillDispatcher.pm \
	lib/Developer/Dashboard/SkillManager.pm \
	lib/Developer/Dashboard/StreamDrain.pm \
	lib/Developer/Dashboard/System/Menu.pm \
	lib/Developer/Dashboard/SystemMenu.pm \
	lib/Developer/Dashboard/SystemMenu/Runner.pm \
	lib/Developer/Dashboard/TextUtils.pm \
	lib/Developer/Dashboard/TimeUtils.pm \
	lib/Developer/Dashboard/UpdateManager.pm \
	lib/Developer/Dashboard/Version.pm \
	lib/Developer/Dashboard/Web/App.pm \
	lib/Developer/Dashboard/Web/DancerApp.pm \
	lib/Developer/Dashboard/Web/Server.pm \
	lib/Developer/Dashboard/Web/Server/Daemon.pm \
	lib/Developer/Dashboard/WebSocket.pm \
	lib/Developer/Dashboard/Zipper.pm


# --- MakeMaker platform_constants section:
MM_Unix_VERSION = 7.70
PERL_MALLOC_DEF = -DPERL_EXTMALLOC_DEF -Dmalloc=Perl_malloc -Dfree=Perl_mfree -Drealloc=Perl_realloc -Dcalloc=Perl_calloc


# --- MakeMaker tool_autosplit section:
# Usage: $(AUTOSPLITFILE) FileToSplit AutoDirToSplitInto
AUTOSPLITFILE = $(ABSPERLRUN)  -e 'use AutoSplit;  autosplit($$$$ARGV[0], $$$$ARGV[1], 0, 1, 1)' --



# --- MakeMaker tool_xsubpp section:

XSUBPPDIR = /usr/share/perl/5.38/ExtUtils
XSUBPP = "$(XSUBPPDIR)$(DFSEP)xsubpp"
XSUBPPRUN = $(PERLRUN) $(XSUBPP)
XSPROTOARG = 
XSUBPPDEPS = /usr/share/perl/5.38/ExtUtils/typemap /usr/share/perl/5.38/ExtUtils$(DFSEP)xsubpp
XSUBPPARGS = -typemap '/usr/share/perl/5.38/ExtUtils/typemap'
XSUBPP_EXTRA_ARGS =


# --- MakeMaker tools_other section:
SHELL = /bin/sh
CHMOD = chmod
CP = cp
MV = mv
NOOP = $(TRUE)
NOECHO = @
RM_F = rm -f
RM_RF = rm -rf
TEST_F = test -f
TOUCH = touch
UMASK_NULL = umask 0
DEV_NULL = > /dev/null 2>&1
MKPATH = $(ABSPERLRUN) -MExtUtils::Command -e 'mkpath' --
EQUALIZE_TIMESTAMP = $(ABSPERLRUN) -MExtUtils::Command -e 'eqtime' --
FALSE = false
TRUE = true
ECHO = echo
ECHO_N = echo -n
UNINST = 0
VERBINST = 0
MOD_INSTALL = $(ABSPERLRUN) -MExtUtils::Install -e 'install([ from_to => {@ARGV}, verbose => '\''$(VERBINST)'\'', uninstall_shadows => '\''$(UNINST)'\'', dir_mode => '\''$(PERM_DIR)'\'' ]);' --
DOC_INSTALL = $(ABSPERLRUN) -MExtUtils::Command::MM -e 'perllocal_install' --
UNINSTALL = $(ABSPERLRUN) -MExtUtils::Command::MM -e 'uninstall' --
WARN_IF_OLD_PACKLIST = $(ABSPERLRUN) -MExtUtils::Command::MM -e 'warn_if_old_packlist' --
MACROSTART = 
MACROEND = 
USEMAKEFILE = -f
FIXIN = $(ABSPERLRUN) -MExtUtils::MY -e 'MY->fixin(shift)' --
CP_NONEMPTY = $(ABSPERLRUN) -MExtUtils::Command::MM -e 'cp_nonempty' --


# --- MakeMaker makemakerdflt section:
makemakerdflt : all
	$(NOECHO) $(NOOP)


# --- MakeMaker dist section:
TAR = tar
TARFLAGS = cvf
ZIP = zip
ZIPFLAGS = -r
COMPRESS = gzip --best
SUFFIX = .gz
SHAR = shar
PREOP = $(NOECHO) $(NOOP)
POSTOP = $(NOECHO) $(NOOP)
TO_UNIX = $(NOECHO) $(NOOP)
CI = ci -u
RCS_LABEL = rcs -Nv$(VERSION_SYM): -q
DIST_CP = best
DIST_DEFAULT = tardist
DISTNAME = Developer-Dashboard
DISTVNAME = Developer-Dashboard-6.41


# --- MakeMaker macro section:


# --- MakeMaker depend section:
xlib/HtmlEscape$(OBJ_EXT) : xlib/GoRoutineEvent.h xlib/GoRoutineEngine.h xlib/SystemMenuNative.h
xlib/HtmlEscape.c : xlib/GoRoutine012.xs xlib/GoRoutineProcess.xs xlib/GoRoutineEvent.h xlib/GoRoutineEngine.h xlib/GoRoutineProcessNative.h xlib/Native.xs xlib/SystemMenu.xs xlib/SystemMenuNative.h


# --- MakeMaker cflags section:

CCFLAGS = -D_REENTRANT -D_GNU_SOURCE -DDEBIAN -fwrapv -fno-strict-aliasing -pipe -I/usr/local/include -D_LARGEFILE_SOURCE -D_FILE_OFFSET_BITS=64 -pthread
OPTIMIZE = -O2 -g
PERLTYPE = 
MPOLLUTE = 


# --- MakeMaker const_loadlibs section:

# Developer::Dashboard might depend on some other libraries:
# See ExtUtils::Liblist for details
#
EXTRALIBS = 
LDLOADLIBS = -ldl
BSLOADLIBS = 


# --- MakeMaker const_cccmd section:
CCCMD = $(CC) -c $(PASTHRU_INC) $(INC) \
	$(CCFLAGS) $(OPTIMIZE) \
	$(PERLTYPE) $(MPOLLUTE) $(DEFINE_VERSION) \
	$(XS_DEFINE_VERSION)

# --- MakeMaker post_constants section:


# --- MakeMaker pasthru section:

PASTHRU = LIBPERL_A="$(LIBPERL_A)"\
	LINKTYPE="$(LINKTYPE)"\
	OPTIMIZE="$(OPTIMIZE)"\
	LD="$(LD)"\
	PREFIX="$(PREFIX)"\
	PASTHRU_DEFINE='$(DEFINE) $(PASTHRU_DEFINE)'\
	PASTHRU_INC='-Ixlib $(PASTHRU_INC)'


# --- MakeMaker special_targets section:
.SUFFIXES : .xs .c .C .cpp .i .s .cxx .cc $(OBJ_EXT)

.PHONY: all config static dynamic test linkext manifest blibdirs clean realclean disttest distdir pure_all subdirs clean_subdirs makemakerdflt manifypods realclean_subdirs subdirs_dynamic subdirs_pure_nolink subdirs_static subdirs-test_dynamic subdirs-test_static test_dynamic test_static



# --- MakeMaker c_o section:

.c.i:
	$(CPPRUN) -c $(PASTHRU_INC) $(INC) \
	$(CCFLAGS) $(OPTIMIZE) \
	$(PERLTYPE) $(MPOLLUTE) $(DEFINE_VERSION) \
	$(XS_DEFINE_VERSION) $(CCCDLFLAGS) "-I$(PERL_INC)" $(PASTHRU_DEFINE) $(DEFINE) $*.c > $*.i

.c.s :
	$(CCCMD) -S $(CCCDLFLAGS) "-I$(PERL_INC)" $(PASTHRU_DEFINE) $(DEFINE) $*.c 

.c$(OBJ_EXT) :
	$(CCCMD) $(CCCDLFLAGS) "-I$(PERL_INC)" $(PASTHRU_DEFINE) $(DEFINE) $*.c

.cpp$(OBJ_EXT) :
	$(CCCMD) $(CCCDLFLAGS) "-I$(PERL_INC)" $(PASTHRU_DEFINE) $(DEFINE) $*.cpp

.cxx$(OBJ_EXT) :
	$(CCCMD) $(CCCDLFLAGS) "-I$(PERL_INC)" $(PASTHRU_DEFINE) $(DEFINE) $*.cxx

.cc$(OBJ_EXT) :
	$(CCCMD) $(CCCDLFLAGS) "-I$(PERL_INC)" $(PASTHRU_DEFINE) $(DEFINE) $*.cc

.C$(OBJ_EXT) :
	$(CCCMD) $(CCCDLFLAGS) "-I$(PERL_INC)" $(PASTHRU_DEFINE) $(DEFINE) $*.C


# --- MakeMaker xs_c section:

.xs.c:
	$(XSUBPPRUN) $(XSPROTOARG) $(XSUBPPARGS) $(XSUBPP_EXTRA_ARGS) $*.xs > $*.xsc
	$(MV) $*.xsc $*.c


# --- MakeMaker xs_o section:
.xs$(OBJ_EXT) :
	$(XSUBPPRUN) $(XSPROTOARG) $(XSUBPPARGS) $*.xs > $*.xsc
	$(MV) $*.xsc $*.c
	$(CCCMD) $(CCCDLFLAGS) "-I$(PERL_INC)" $(PASTHRU_DEFINE) $(DEFINE) $*.c 


# --- MakeMaker top_targets section:
all :: pure_all manifypods
	$(NOECHO) $(NOOP)

pure_all :: config pm_to_blib subdirs linkext
	$(NOECHO) $(NOOP)

subdirs :: $(MYEXTLIB)
	$(NOECHO) $(NOOP)

config :: $(FIRST_MAKEFILE) blibdirs
	$(NOECHO) $(NOOP)

help :
	perldoc ExtUtils::MakeMaker


# --- MakeMaker blibdirs section:
blibdirs : $(INST_LIBDIR)$(DFSEP).exists $(INST_ARCHLIB)$(DFSEP).exists $(INST_AUTODIR)$(DFSEP).exists $(INST_ARCHAUTODIR)$(DFSEP).exists $(INST_BIN)$(DFSEP).exists $(INST_SCRIPT)$(DFSEP).exists $(INST_MAN1DIR)$(DFSEP).exists $(INST_MAN3DIR)$(DFSEP).exists
	$(NOECHO) $(NOOP)

# Backwards compat with 6.18 through 6.25
blibdirs.ts : blibdirs
	$(NOECHO) $(NOOP)

$(INST_LIBDIR)$(DFSEP).exists :: Makefile.PL
	$(NOECHO) $(MKPATH) $(INST_LIBDIR)
	$(NOECHO) $(CHMOD) $(PERM_DIR) $(INST_LIBDIR)
	$(NOECHO) $(TOUCH) $(INST_LIBDIR)$(DFSEP).exists

$(INST_ARCHLIB)$(DFSEP).exists :: Makefile.PL
	$(NOECHO) $(MKPATH) $(INST_ARCHLIB)
	$(NOECHO) $(CHMOD) $(PERM_DIR) $(INST_ARCHLIB)
	$(NOECHO) $(TOUCH) $(INST_ARCHLIB)$(DFSEP).exists

$(INST_AUTODIR)$(DFSEP).exists :: Makefile.PL
	$(NOECHO) $(MKPATH) $(INST_AUTODIR)
	$(NOECHO) $(CHMOD) $(PERM_DIR) $(INST_AUTODIR)
	$(NOECHO) $(TOUCH) $(INST_AUTODIR)$(DFSEP).exists

$(INST_ARCHAUTODIR)$(DFSEP).exists :: Makefile.PL
	$(NOECHO) $(MKPATH) $(INST_ARCHAUTODIR)
	$(NOECHO) $(CHMOD) $(PERM_DIR) $(INST_ARCHAUTODIR)
	$(NOECHO) $(TOUCH) $(INST_ARCHAUTODIR)$(DFSEP).exists

$(INST_BIN)$(DFSEP).exists :: Makefile.PL
	$(NOECHO) $(MKPATH) $(INST_BIN)
	$(NOECHO) $(CHMOD) $(PERM_DIR) $(INST_BIN)
	$(NOECHO) $(TOUCH) $(INST_BIN)$(DFSEP).exists

$(INST_SCRIPT)$(DFSEP).exists :: Makefile.PL
	$(NOECHO) $(MKPATH) $(INST_SCRIPT)
	$(NOECHO) $(CHMOD) $(PERM_DIR) $(INST_SCRIPT)
	$(NOECHO) $(TOUCH) $(INST_SCRIPT)$(DFSEP).exists

$(INST_MAN1DIR)$(DFSEP).exists :: Makefile.PL
	$(NOECHO) $(MKPATH) $(INST_MAN1DIR)
	$(NOECHO) $(CHMOD) $(PERM_DIR) $(INST_MAN1DIR)
	$(NOECHO) $(TOUCH) $(INST_MAN1DIR)$(DFSEP).exists

$(INST_MAN3DIR)$(DFSEP).exists :: Makefile.PL
	$(NOECHO) $(MKPATH) $(INST_MAN3DIR)
	$(NOECHO) $(CHMOD) $(PERM_DIR) $(INST_MAN3DIR)
	$(NOECHO) $(TOUCH) $(INST_MAN3DIR)$(DFSEP).exists



# --- MakeMaker linkext section:

linkext :: dynamic
	$(NOECHO) $(NOOP)


# --- MakeMaker dlsyms section:


# --- MakeMaker dynamic_bs section:
BOOTSTRAP = $(BASEEXT).bs

# As Mkbootstrap might not write a file (if none is required)
# we use touch to prevent make continually trying to remake it.
# The DynaLoader only reads a non-empty file.
$(BASEEXT).bs : $(FIRST_MAKEFILE) $(BOOTDEP)
	$(NOECHO) $(ECHO) "Running Mkbootstrap for $(BASEEXT) ($(BSLOADLIBS))"
	$(NOECHO) $(PERLRUN) \
		"-MExtUtils::Mkbootstrap" \
		-e "Mkbootstrap('$(BASEEXT)','$(BSLOADLIBS)');"
	$(NOECHO) $(TOUCH) "$(BASEEXT).bs"
	$(CHMOD) $(PERM_RW) "$(BASEEXT).bs"

$(INST_ARCHAUTODIR)/$(BASEEXT).bs : $(BASEEXT).bs $(INST_ARCHAUTODIR)$(DFSEP).exists
	$(NOECHO) $(RM_RF) $(INST_ARCHAUTODIR)/$(BASEEXT).bs
	- $(CP_NONEMPTY) $(BASEEXT).bs $(INST_ARCHAUTODIR)/$(BASEEXT).bs $(PERM_RW)


# --- MakeMaker dynamic section:

dynamic :: $(FIRST_MAKEFILE) config $(INST_BOOT) $(INST_DYNAMIC)
	$(NOECHO) $(NOOP)


# --- MakeMaker dynamic_lib section:
# This section creates the dynamically loadable objects from relevant
# objects and possibly $(MYEXTLIB).
ARMAYBE = :
OTHERLDFLAGS = 
INST_DYNAMIC_DEP = 
INST_DYNAMIC_FIX = 

$(INST_DYNAMIC) : $(OBJECT) $(MYEXTLIB) $(INST_ARCHAUTODIR)$(DFSEP).exists $(EXPORT_LIST) $(PERL_ARCHIVEDEP) $(PERL_ARCHIVE_AFTER) $(INST_DYNAMIC_DEP) 
	$(RM_F) $@
	$(LD)  $(LDDLFLAGS)  $(LDFROM) $(OTHERLDFLAGS) -o $@ $(MYEXTLIB) \
	  $(PERL_ARCHIVE) $(LDLOADLIBS) $(PERL_ARCHIVE_AFTER) $(EXPORT_LIST) \
	  $(INST_DYNAMIC_FIX)
	$(CHMOD) $(PERM_RWX) $@


# --- MakeMaker static section:

## $(INST_PM) has been moved to the all: target.
## It remains here for awhile to allow for old usage: "make static"
static :: $(FIRST_MAKEFILE) $(INST_STATIC)
	$(NOECHO) $(NOOP)


# --- MakeMaker static_lib section:
$(INST_STATIC): $(OBJECT) $(MYEXTLIB) $(INST_ARCHAUTODIR)$(DFSEP).exists
	$(RM_F) "$@"
	$(FULL_AR) $(AR_STATIC_ARGS) "$@" $(OBJECT)
	$(RANLIB) "$@"
	$(CHMOD) $(PERM_RWX) $@
	$(NOECHO) $(ECHO) "$(EXTRALIBS)" > $(INST_ARCHAUTODIR)$(DFSEP)extralibs.ld


# --- MakeMaker manifypods section:

POD2MAN_EXE = $(PERLRUN) "-MExtUtils::Command::MM" -e pod2man "--"
POD2MAN = $(POD2MAN_EXE)


manifypods : pure_all config  \
	CONTRIBUTING.pod \
	SECURITY.pod \
	bin/d2 \
	lib/Developer/Dashboard.pm \
	lib/Developer/Dashboard/ActionRunner.pm \
	lib/Developer/Dashboard/Auth.pm \
	lib/Developer/Dashboard/CLI/API.pm \
	lib/Developer/Dashboard/CLI/Ask.pm \
	lib/Developer/Dashboard/CLI/Complete.pm \
	lib/Developer/Dashboard/CLI/Files.pm \
	lib/Developer/Dashboard/CLI/Help.pm \
	lib/Developer/Dashboard/CLI/OpenFile.pm \
	lib/Developer/Dashboard/CLI/OpenFileChooser.pm \
	lib/Developer/Dashboard/CLI/OpenFileGrep.pm \
	lib/Developer/Dashboard/CLI/OpenFileJavaSource.pm \
	lib/Developer/Dashboard/CLI/OpenFileRg.pm \
	lib/Developer/Dashboard/CLI/OpenFileUtil.pm \
	lib/Developer/Dashboard/CLI/Paths.pm \
	lib/Developer/Dashboard/CLI/Progress.pm \
	lib/Developer/Dashboard/CLI/Query.pm \
	lib/Developer/Dashboard/CLI/RuntimeControl.pm \
	lib/Developer/Dashboard/CLI/SeededPages.pm \
	lib/Developer/Dashboard/CLI/Skills.pm \
	lib/Developer/Dashboard/CLI/Source.pm \
	lib/Developer/Dashboard/CLI/Suggest.pm \
	lib/Developer/Dashboard/CLI/TableHelpers.pm \
	lib/Developer/Dashboard/CLI/Ticket.pm \
	lib/Developer/Dashboard/CLI/Upgrade.pm \
	lib/Developer/Dashboard/CLI/Which.pm \
	lib/Developer/Dashboard/Codec.pm \
	lib/Developer/Dashboard/Collector.pm \
	lib/Developer/Dashboard/CollectorRunner.pm \
	lib/Developer/Dashboard/CommandRunner.pm \
	lib/Developer/Dashboard/Config.pm \
	lib/Developer/Dashboard/CronSchedule.pm \
	lib/Developer/Dashboard/Crypto/PBKDF2.pm \
	lib/Developer/Dashboard/DataHelper.pm \
	lib/Developer/Dashboard/DirEntries.pm \
	lib/Developer/Dashboard/DockerCompose.pm \
	lib/Developer/Dashboard/Doctor.pm \
	lib/Developer/Dashboard/EnvAudit.pm \
	lib/Developer/Dashboard/EnvInclude.pm \
	lib/Developer/Dashboard/EnvLoader.pm \
	lib/Developer/Dashboard/File.pm \
	lib/Developer/Dashboard/FileRegistry.pm \
	lib/Developer/Dashboard/FileSlurp.pm \
	lib/Developer/Dashboard/Folder.pm \
	lib/Developer/Dashboard/GoRoutine.pm \
	lib/Developer/Dashboard/Guide/Access.pod \
	lib/Developer/Dashboard/Guide/Collectors.pod \
	lib/Developer/Dashboard/Guide/Docker.pod \
	lib/Developer/Dashboard/Guide/Embedding.pod \
	lib/Developer/Dashboard/Guide/EnvFiles.pod \
	lib/Developer/Dashboard/Guide/FAQ.pod \
	lib/Developer/Dashboard/Guide/Features.pod \
	lib/Developer/Dashboard/Guide/Maintainer.pod \
	lib/Developer/Dashboard/Guide/Namespacing.pod \
	lib/Developer/Dashboard/Guide/Pages.pod \
	lib/Developer/Dashboard/Guide/Prompt.pod \
	lib/Developer/Dashboard/Guide/Runtime.pod \
	lib/Developer/Dashboard/Guide/Skills.pod \
	lib/Developer/Dashboard/Guide/WebSocket.pod \
	lib/Developer/Dashboard/Handle.pm \
	lib/Developer/Dashboard/Housekeeper.pm \
	lib/Developer/Dashboard/HtmlEscape.pm \
	lib/Developer/Dashboard/IndicatorStore.pm \
	lib/Developer/Dashboard/IndicatorStore/Watch.pm \
	lib/Developer/Dashboard/InternalCLI.pm \
	lib/Developer/Dashboard/IsoTimestamp.pm \
	lib/Developer/Dashboard/JSON.pm \
	lib/Developer/Dashboard/PageDocument.pm \
	lib/Developer/Dashboard/PageResolver.pm \
	lib/Developer/Dashboard/PageRuntime.pm \
	lib/Developer/Dashboard/PageRuntime/StreamHandle.pm \
	lib/Developer/Dashboard/PageStore.pm \
	lib/Developer/Dashboard/PathIdentity.pm \
	lib/Developer/Dashboard/PathRegistry.pm \
	lib/Developer/Dashboard/PathsRegistryArg.pm \
	lib/Developer/Dashboard/PerlEnv.pm \
	lib/Developer/Dashboard/Platform.pm \
	lib/Developer/Dashboard/ProcessSupervision.pm \
	lib/Developer/Dashboard/Prompt.pm \
	lib/Developer/Dashboard/Runtime/Result.pm \
	lib/Developer/Dashboard/RuntimeManager.pm \
	lib/Developer/Dashboard/SKILLS.pm \
	lib/Developer/Dashboard/SeedSync.pm \
	lib/Developer/Dashboard/SessionStore.pm \
	lib/Developer/Dashboard/SkillDispatcher.pm \
	lib/Developer/Dashboard/SkillManager.pm \
	lib/Developer/Dashboard/StreamDrain.pm \
	lib/Developer/Dashboard/System/Menu.pm \
	lib/Developer/Dashboard/SystemMenu.pm \
	lib/Developer/Dashboard/SystemMenu/Runner.pm \
	lib/Developer/Dashboard/TextUtils.pm \
	lib/Developer/Dashboard/TimeUtils.pm \
	lib/Developer/Dashboard/UpdateManager.pm \
	lib/Developer/Dashboard/Version.pm \
	lib/Developer/Dashboard/Web/App.pm \
	lib/Developer/Dashboard/Web/DancerApp.pm \
	lib/Developer/Dashboard/Web/Server.pm \
	lib/Developer/Dashboard/Web/Server/Daemon.pm \
	lib/Developer/Dashboard/WebSocket.pm \
	lib/Developer/Dashboard/Zipper.pm
	$(NOECHO) $(POD2MAN) --section=$(MAN1EXT) --perm_rw=$(PERM_RW) -u \
	  bin/d2 $(INST_MAN1DIR)/d2.$(MAN1EXT) 
	$(NOECHO) $(POD2MAN) --section=$(MAN3EXT) --perm_rw=$(PERM_RW) -u \
	  CONTRIBUTING.pod $(INST_MAN3DIR)/Developer::CONTRIBUTING.$(MAN3EXT) \
	  SECURITY.pod $(INST_MAN3DIR)/Developer::SECURITY.$(MAN3EXT) \
	  lib/Developer/Dashboard.pm $(INST_MAN3DIR)/Developer::Dashboard.$(MAN3EXT) \
	  lib/Developer/Dashboard/ActionRunner.pm $(INST_MAN3DIR)/Developer::Dashboard::ActionRunner.$(MAN3EXT) \
	  lib/Developer/Dashboard/Auth.pm $(INST_MAN3DIR)/Developer::Dashboard::Auth.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/API.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::API.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/Ask.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::Ask.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/Complete.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::Complete.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/Files.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::Files.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/Help.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::Help.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/OpenFile.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::OpenFile.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/OpenFileChooser.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::OpenFileChooser.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/OpenFileGrep.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::OpenFileGrep.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/OpenFileJavaSource.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::OpenFileJavaSource.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/OpenFileRg.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::OpenFileRg.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/OpenFileUtil.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::OpenFileUtil.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/Paths.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::Paths.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/Progress.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::Progress.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/Query.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::Query.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/RuntimeControl.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::RuntimeControl.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/SeededPages.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::SeededPages.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/Skills.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::Skills.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/Source.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::Source.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/Suggest.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::Suggest.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/TableHelpers.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::TableHelpers.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/Ticket.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::Ticket.$(MAN3EXT) \
	  lib/Developer/Dashboard/CLI/Upgrade.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::Upgrade.$(MAN3EXT) 
	$(NOECHO) $(POD2MAN) --section=$(MAN3EXT) --perm_rw=$(PERM_RW) -u \
	  lib/Developer/Dashboard/CLI/Which.pm $(INST_MAN3DIR)/Developer::Dashboard::CLI::Which.$(MAN3EXT) \
	  lib/Developer/Dashboard/Codec.pm $(INST_MAN3DIR)/Developer::Dashboard::Codec.$(MAN3EXT) \
	  lib/Developer/Dashboard/Collector.pm $(INST_MAN3DIR)/Developer::Dashboard::Collector.$(MAN3EXT) \
	  lib/Developer/Dashboard/CollectorRunner.pm $(INST_MAN3DIR)/Developer::Dashboard::CollectorRunner.$(MAN3EXT) \
	  lib/Developer/Dashboard/CommandRunner.pm $(INST_MAN3DIR)/Developer::Dashboard::CommandRunner.$(MAN3EXT) \
	  lib/Developer/Dashboard/Config.pm $(INST_MAN3DIR)/Developer::Dashboard::Config.$(MAN3EXT) \
	  lib/Developer/Dashboard/CronSchedule.pm $(INST_MAN3DIR)/Developer::Dashboard::CronSchedule.$(MAN3EXT) \
	  lib/Developer/Dashboard/Crypto/PBKDF2.pm $(INST_MAN3DIR)/Developer::Dashboard::Crypto::PBKDF2.$(MAN3EXT) \
	  lib/Developer/Dashboard/DataHelper.pm $(INST_MAN3DIR)/Developer::Dashboard::DataHelper.$(MAN3EXT) \
	  lib/Developer/Dashboard/DirEntries.pm $(INST_MAN3DIR)/Developer::Dashboard::DirEntries.$(MAN3EXT) \
	  lib/Developer/Dashboard/DockerCompose.pm $(INST_MAN3DIR)/Developer::Dashboard::DockerCompose.$(MAN3EXT) \
	  lib/Developer/Dashboard/Doctor.pm $(INST_MAN3DIR)/Developer::Dashboard::Doctor.$(MAN3EXT) \
	  lib/Developer/Dashboard/EnvAudit.pm $(INST_MAN3DIR)/Developer::Dashboard::EnvAudit.$(MAN3EXT) \
	  lib/Developer/Dashboard/EnvInclude.pm $(INST_MAN3DIR)/Developer::Dashboard::EnvInclude.$(MAN3EXT) \
	  lib/Developer/Dashboard/EnvLoader.pm $(INST_MAN3DIR)/Developer::Dashboard::EnvLoader.$(MAN3EXT) \
	  lib/Developer/Dashboard/File.pm $(INST_MAN3DIR)/Developer::Dashboard::File.$(MAN3EXT) \
	  lib/Developer/Dashboard/FileRegistry.pm $(INST_MAN3DIR)/Developer::Dashboard::FileRegistry.$(MAN3EXT) \
	  lib/Developer/Dashboard/FileSlurp.pm $(INST_MAN3DIR)/Developer::Dashboard::FileSlurp.$(MAN3EXT) \
	  lib/Developer/Dashboard/Folder.pm $(INST_MAN3DIR)/Developer::Dashboard::Folder.$(MAN3EXT) \
	  lib/Developer/Dashboard/GoRoutine.pm $(INST_MAN3DIR)/Developer::Dashboard::GoRoutine.$(MAN3EXT) \
	  lib/Developer/Dashboard/Guide/Access.pod $(INST_MAN3DIR)/Developer::Dashboard::Guide::Access.$(MAN3EXT) \
	  lib/Developer/Dashboard/Guide/Collectors.pod $(INST_MAN3DIR)/Developer::Dashboard::Guide::Collectors.$(MAN3EXT) \
	  lib/Developer/Dashboard/Guide/Docker.pod $(INST_MAN3DIR)/Developer::Dashboard::Guide::Docker.$(MAN3EXT) \
	  lib/Developer/Dashboard/Guide/Embedding.pod $(INST_MAN3DIR)/Developer::Dashboard::Guide::Embedding.$(MAN3EXT) \
	  lib/Developer/Dashboard/Guide/EnvFiles.pod $(INST_MAN3DIR)/Developer::Dashboard::Guide::EnvFiles.$(MAN3EXT) \
	  lib/Developer/Dashboard/Guide/FAQ.pod $(INST_MAN3DIR)/Developer::Dashboard::Guide::FAQ.$(MAN3EXT) \
	  lib/Developer/Dashboard/Guide/Features.pod $(INST_MAN3DIR)/Developer::Dashboard::Guide::Features.$(MAN3EXT) 
	$(NOECHO) $(POD2MAN) --section=$(MAN3EXT) --perm_rw=$(PERM_RW) -u \
	  lib/Developer/Dashboard/Guide/Maintainer.pod $(INST_MAN3DIR)/Developer::Dashboard::Guide::Maintainer.$(MAN3EXT) \
	  lib/Developer/Dashboard/Guide/Namespacing.pod $(INST_MAN3DIR)/Developer::Dashboard::Guide::Namespacing.$(MAN3EXT) \
	  lib/Developer/Dashboard/Guide/Pages.pod $(INST_MAN3DIR)/Developer::Dashboard::Guide::Pages.$(MAN3EXT) \
	  lib/Developer/Dashboard/Guide/Prompt.pod $(INST_MAN3DIR)/Developer::Dashboard::Guide::Prompt.$(MAN3EXT) \
	  lib/Developer/Dashboard/Guide/Runtime.pod $(INST_MAN3DIR)/Developer::Dashboard::Guide::Runtime.$(MAN3EXT) \
	  lib/Developer/Dashboard/Guide/Skills.pod $(INST_MAN3DIR)/Developer::Dashboard::Guide::Skills.$(MAN3EXT) \
	  lib/Developer/Dashboard/Guide/WebSocket.pod $(INST_MAN3DIR)/Developer::Dashboard::Guide::WebSocket.$(MAN3EXT) \
	  lib/Developer/Dashboard/Handle.pm $(INST_MAN3DIR)/Developer::Dashboard::Handle.$(MAN3EXT) \
	  lib/Developer/Dashboard/Housekeeper.pm $(INST_MAN3DIR)/Developer::Dashboard::Housekeeper.$(MAN3EXT) \
	  lib/Developer/Dashboard/HtmlEscape.pm $(INST_MAN3DIR)/Developer::Dashboard::HtmlEscape.$(MAN3EXT) \
	  lib/Developer/Dashboard/IndicatorStore.pm $(INST_MAN3DIR)/Developer::Dashboard::IndicatorStore.$(MAN3EXT) \
	  lib/Developer/Dashboard/IndicatorStore/Watch.pm $(INST_MAN3DIR)/Developer::Dashboard::IndicatorStore::Watch.$(MAN3EXT) \
	  lib/Developer/Dashboard/InternalCLI.pm $(INST_MAN3DIR)/Developer::Dashboard::InternalCLI.$(MAN3EXT) \
	  lib/Developer/Dashboard/IsoTimestamp.pm $(INST_MAN3DIR)/Developer::Dashboard::IsoTimestamp.$(MAN3EXT) \
	  lib/Developer/Dashboard/JSON.pm $(INST_MAN3DIR)/Developer::Dashboard::JSON.$(MAN3EXT) \
	  lib/Developer/Dashboard/PageDocument.pm $(INST_MAN3DIR)/Developer::Dashboard::PageDocument.$(MAN3EXT) \
	  lib/Developer/Dashboard/PageResolver.pm $(INST_MAN3DIR)/Developer::Dashboard::PageResolver.$(MAN3EXT) \
	  lib/Developer/Dashboard/PageRuntime.pm $(INST_MAN3DIR)/Developer::Dashboard::PageRuntime.$(MAN3EXT) \
	  lib/Developer/Dashboard/PageRuntime/StreamHandle.pm $(INST_MAN3DIR)/Developer::Dashboard::PageRuntime::StreamHandle.$(MAN3EXT) \
	  lib/Developer/Dashboard/PageStore.pm $(INST_MAN3DIR)/Developer::Dashboard::PageStore.$(MAN3EXT) \
	  lib/Developer/Dashboard/PathIdentity.pm $(INST_MAN3DIR)/Developer::Dashboard::PathIdentity.$(MAN3EXT) \
	  lib/Developer/Dashboard/PathRegistry.pm $(INST_MAN3DIR)/Developer::Dashboard::PathRegistry.$(MAN3EXT) \
	  lib/Developer/Dashboard/PathsRegistryArg.pm $(INST_MAN3DIR)/Developer::Dashboard::PathsRegistryArg.$(MAN3EXT) \
	  lib/Developer/Dashboard/PerlEnv.pm $(INST_MAN3DIR)/Developer::Dashboard::PerlEnv.$(MAN3EXT) \
	  lib/Developer/Dashboard/Platform.pm $(INST_MAN3DIR)/Developer::Dashboard::Platform.$(MAN3EXT) \
	  lib/Developer/Dashboard/ProcessSupervision.pm $(INST_MAN3DIR)/Developer::Dashboard::ProcessSupervision.$(MAN3EXT) 
	$(NOECHO) $(POD2MAN) --section=$(MAN3EXT) --perm_rw=$(PERM_RW) -u \
	  lib/Developer/Dashboard/Prompt.pm $(INST_MAN3DIR)/Developer::Dashboard::Prompt.$(MAN3EXT) \
	  lib/Developer/Dashboard/Runtime/Result.pm $(INST_MAN3DIR)/Developer::Dashboard::Runtime::Result.$(MAN3EXT) \
	  lib/Developer/Dashboard/RuntimeManager.pm $(INST_MAN3DIR)/Developer::Dashboard::RuntimeManager.$(MAN3EXT) \
	  lib/Developer/Dashboard/SKILLS.pm $(INST_MAN3DIR)/Developer::Dashboard::SKILLS.$(MAN3EXT) \
	  lib/Developer/Dashboard/SeedSync.pm $(INST_MAN3DIR)/Developer::Dashboard::SeedSync.$(MAN3EXT) \
	  lib/Developer/Dashboard/SessionStore.pm $(INST_MAN3DIR)/Developer::Dashboard::SessionStore.$(MAN3EXT) \
	  lib/Developer/Dashboard/SkillDispatcher.pm $(INST_MAN3DIR)/Developer::Dashboard::SkillDispatcher.$(MAN3EXT) \
	  lib/Developer/Dashboard/SkillManager.pm $(INST_MAN3DIR)/Developer::Dashboard::SkillManager.$(MAN3EXT) \
	  lib/Developer/Dashboard/StreamDrain.pm $(INST_MAN3DIR)/Developer::Dashboard::StreamDrain.$(MAN3EXT) \
	  lib/Developer/Dashboard/System/Menu.pm $(INST_MAN3DIR)/Developer::Dashboard::System::Menu.$(MAN3EXT) \
	  lib/Developer/Dashboard/SystemMenu.pm $(INST_MAN3DIR)/Developer::Dashboard::SystemMenu.$(MAN3EXT) \
	  lib/Developer/Dashboard/SystemMenu/Runner.pm $(INST_MAN3DIR)/Developer::Dashboard::SystemMenu::Runner.$(MAN3EXT) \
	  lib/Developer/Dashboard/TextUtils.pm $(INST_MAN3DIR)/Developer::Dashboard::TextUtils.$(MAN3EXT) \
	  lib/Developer/Dashboard/TimeUtils.pm $(INST_MAN3DIR)/Developer::Dashboard::TimeUtils.$(MAN3EXT) \
	  lib/Developer/Dashboard/UpdateManager.pm $(INST_MAN3DIR)/Developer::Dashboard::UpdateManager.$(MAN3EXT) \
	  lib/Developer/Dashboard/Version.pm $(INST_MAN3DIR)/Developer::Dashboard::Version.$(MAN3EXT) \
	  lib/Developer/Dashboard/Web/App.pm $(INST_MAN3DIR)/Developer::Dashboard::Web::App.$(MAN3EXT) \
	  lib/Developer/Dashboard/Web/DancerApp.pm $(INST_MAN3DIR)/Developer::Dashboard::Web::DancerApp.$(MAN3EXT) \
	  lib/Developer/Dashboard/Web/Server.pm $(INST_MAN3DIR)/Developer::Dashboard::Web::Server.$(MAN3EXT) \
	  lib/Developer/Dashboard/Web/Server/Daemon.pm $(INST_MAN3DIR)/Developer::Dashboard::Web::Server::Daemon.$(MAN3EXT) \
	  lib/Developer/Dashboard/WebSocket.pm $(INST_MAN3DIR)/Developer::Dashboard::WebSocket.$(MAN3EXT) \
	  lib/Developer/Dashboard/Zipper.pm $(INST_MAN3DIR)/Developer::Dashboard::Zipper.$(MAN3EXT) 




# --- MakeMaker processPL section:


# --- MakeMaker installbin section:

EXE_FILES = bin/d2

pure_all :: $(INST_SCRIPT)/d2
	$(NOECHO) $(NOOP)

realclean ::
	$(RM_F) \
	  $(INST_SCRIPT)/d2 

$(INST_SCRIPT)/d2 : bin/d2 $(FIRST_MAKEFILE) $(INST_SCRIPT)$(DFSEP).exists $(INST_BIN)$(DFSEP).exists
	$(NOECHO) $(RM_F) $(INST_SCRIPT)/d2
	$(CP) bin/d2 $(INST_SCRIPT)/d2
	$(FIXIN) $(INST_SCRIPT)/d2
	-$(NOECHO) $(CHMOD) $(PERM_RWX) $(INST_SCRIPT)/d2



# --- MakeMaker subdirs section:

# none

# --- MakeMaker clean_subdirs section:
clean_subdirs :
	$(NOECHO) $(NOOP)


# --- MakeMaker clean section:

# Delete temporary files but do not touch installed files. We don't delete
# the Makefile here so a later make realclean still has a makefile to use.

clean :: clean_subdirs
	- $(RM_F) \
	  $(BASEEXT).bso $(BASEEXT).def \
	  $(BASEEXT).exp $(BASEEXT).x \
	  $(BOOTSTRAP) $(INST_ARCHAUTODIR)/extralibs.all \
	  $(INST_ARCHAUTODIR)/extralibs.ld $(MAKE_APERL_FILE) \
	  *$(LIB_EXT) *$(OBJ_EXT) \
	  *perl.core MYMETA.json \
	  MYMETA.yml blibdirs.ts \
	  core core.*perl.*.? \
	  core.[0-9] core.[0-9][0-9] \
	  core.[0-9][0-9][0-9] core.[0-9][0-9][0-9][0-9] \
	  core.[0-9][0-9][0-9][0-9][0-9] lib$(BASEEXT).def \
	  mon.out perl \
	  perl$(EXE_EXT) perl.exe \
	  perlmain.c pm_to_blib \
	  pm_to_blib.ts so_locations \
	  tmon.out xlib/HtmlEscape.base \
	  xlib/HtmlEscape.bs xlib/HtmlEscape.bso \
	  xlib/HtmlEscape.c xlib/HtmlEscape.def \
	  xlib/HtmlEscape.exp xlib/HtmlEscape.o \
	  xlib/HtmlEscape_def.old 
	- $(RM_RF) \
	  blib 
	  $(NOECHO) $(RM_F) $(MAKEFILE_OLD)
	- $(MV) $(FIRST_MAKEFILE) $(MAKEFILE_OLD) $(DEV_NULL)


# --- MakeMaker realclean_subdirs section:
# so clean is forced to complete before realclean_subdirs runs
realclean_subdirs : clean
	$(NOECHO) $(NOOP)


# --- MakeMaker realclean section:
# Delete temporary files (via clean) and also delete dist files
realclean purge :: realclean_subdirs
	- $(RM_F) \
	  $(FIRST_MAKEFILE) $(MAKEFILE_OLD) \
	  $(OBJECT) 
	- $(RM_RF) \
	  $(DISTVNAME) 


# --- MakeMaker metafile section:
metafile : create_distdir
	$(NOECHO) $(ECHO) Generating META.yml
	$(NOECHO) $(ECHO) '---' > META_new.yml
	$(NOECHO) $(ECHO) 'abstract: '\''Project-neutral local developer dashboard runtime'\''' >> META_new.yml
	$(NOECHO) $(ECHO) 'author:' >> META_new.yml
	$(NOECHO) $(ECHO) '  - '\''Developer Dashboard Contributors'\''' >> META_new.yml
	$(NOECHO) $(ECHO) 'build_requires:' >> META_new.yml
	$(NOECHO) $(ECHO) '  Devel::Cover: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  ExtUtils::MakeMaker: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Test::Harness: '\''3.48'\''' >> META_new.yml
	$(NOECHO) $(ECHO) 'configure_requires:' >> META_new.yml
	$(NOECHO) $(ECHO) '  ExtUtils::MakeMaker: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  File::ShareDir::Install: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) 'dynamic_config: 1' >> META_new.yml
	$(NOECHO) $(ECHO) 'generated_by: '\''ExtUtils::MakeMaker version 7.70, CPAN::Meta::Converter version 2.150010'\''' >> META_new.yml
	$(NOECHO) $(ECHO) 'license: mit' >> META_new.yml
	$(NOECHO) $(ECHO) 'meta-spec:' >> META_new.yml
	$(NOECHO) $(ECHO) '  url: http://module-build.sourceforge.net/META-spec-v1.4.html' >> META_new.yml
	$(NOECHO) $(ECHO) '  version: '\''1.4'\''' >> META_new.yml
	$(NOECHO) $(ECHO) 'name: Developer-Dashboard' >> META_new.yml
	$(NOECHO) $(ECHO) 'no_index:' >> META_new.yml
	$(NOECHO) $(ECHO) '  directory:' >> META_new.yml
	$(NOECHO) $(ECHO) '    - t' >> META_new.yml
	$(NOECHO) $(ECHO) '    - inc' >> META_new.yml
	$(NOECHO) $(ECHO) 'requires:' >> META_new.yml
	$(NOECHO) $(ECHO) '  Archive::Tar: '\''3.10'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Archive::Zip: '\''1.61'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Capture::Tiny: '\''0.24'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Compress::Raw::Zlib: '\''2.220'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Cpanel::JSON::XS: '\''4.80'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Crypt::URandom: '\''0.55'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Cwd: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Dancer2: v2.3.0' >> META_new.yml
	$(NOECHO) $(ECHO) '  Digest::MD5: '\''2.25'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Digest::SHA: '\''5.96'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  File::Basename: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  File::Find: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  File::Path: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  File::Spec: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  File::Temp: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Filter::Simple: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Getopt::Long: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  HTML::Parser: '\''3.84'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  HTTP::Date: '\''6.08'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  HTTP::Parser::XS: '\''0.18'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  HTTP::Request: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  HTTP::Tiny: '\''0.096'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  IO::Compress::Gzip: '\''2.220'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  IO::Uncompress::Gunzip: '\''2.220'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  JSON::XS: '\''4.05'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  LWP::Protocol::https: '\''6.07'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  LWP::UserAgent: '\''6.83'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  MIME::Base64: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Mozilla::CA: '\''20261020'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Net::Cmd: '\''3.17'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  POSIX: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Plack: '\''1.0057'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Pod::Text: v6.1.1' >> META_new.yml
	$(NOECHO) $(ECHO) '  Socket: '\''2.041'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Starman: '\''0.4019'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Storable: '\''3.41'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  String::Compare::ConstantTime: '\''0.321'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  TOML::Parser: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Template: '\''3.103'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  Time::HiRes: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  URI: '\''5.36'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  URI::Escape: '\''5.36'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  XML::Parser: '\''2.48'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  YAML: '\''1.30'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  YAML::XS: v0.903.0' >> META_new.yml
	$(NOECHO) $(ECHO) '  perl: '\''5.040005'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  strict: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) '  warnings: '\''0'\''' >> META_new.yml
	$(NOECHO) $(ECHO) 'resources:' >> META_new.yml
	$(NOECHO) $(ECHO) '  homepage: https://github.mf/manif3station/developer-dashboard' >> META_new.yml
	$(NOECHO) $(ECHO) 'version: '\''6.41'\''' >> META_new.yml
	$(NOECHO) $(ECHO) 'x_serialization_backend: '\''CPAN::Meta::YAML version 0.018'\''' >> META_new.yml
	-$(NOECHO) $(MV) META_new.yml $(DISTVNAME)/META.yml
	$(NOECHO) $(ECHO) Generating META.json
	$(NOECHO) $(ECHO) '{' > META_new.json
	$(NOECHO) $(ECHO) '   "abstract" : "Project-neutral local developer dashboard runtime",' >> META_new.json
	$(NOECHO) $(ECHO) '   "author" : [' >> META_new.json
	$(NOECHO) $(ECHO) '      "Developer Dashboard Contributors"' >> META_new.json
	$(NOECHO) $(ECHO) '   ],' >> META_new.json
	$(NOECHO) $(ECHO) '   "dynamic_config" : 1,' >> META_new.json
	$(NOECHO) $(ECHO) '   "generated_by" : "ExtUtils::MakeMaker version 7.70, CPAN::Meta::Converter version 2.150010",' >> META_new.json
	$(NOECHO) $(ECHO) '   "license" : [' >> META_new.json
	$(NOECHO) $(ECHO) '      "mit"' >> META_new.json
	$(NOECHO) $(ECHO) '   ],' >> META_new.json
	$(NOECHO) $(ECHO) '   "meta-spec" : {' >> META_new.json
	$(NOECHO) $(ECHO) '      "url" : "http://search.cpan.org/perldoc?CPAN::Meta::Spec",' >> META_new.json
	$(NOECHO) $(ECHO) '      "version" : 2' >> META_new.json
	$(NOECHO) $(ECHO) '   },' >> META_new.json
	$(NOECHO) $(ECHO) '   "name" : "Developer-Dashboard",' >> META_new.json
	$(NOECHO) $(ECHO) '   "no_index" : {' >> META_new.json
	$(NOECHO) $(ECHO) '      "directory" : [' >> META_new.json
	$(NOECHO) $(ECHO) '         "t",' >> META_new.json
	$(NOECHO) $(ECHO) '         "inc"' >> META_new.json
	$(NOECHO) $(ECHO) '      ]' >> META_new.json
	$(NOECHO) $(ECHO) '   },' >> META_new.json
	$(NOECHO) $(ECHO) '   "prereqs" : {' >> META_new.json
	$(NOECHO) $(ECHO) '      "build" : {' >> META_new.json
	$(NOECHO) $(ECHO) '         "requires" : {' >> META_new.json
	$(NOECHO) $(ECHO) '            "ExtUtils::MakeMaker" : "0"' >> META_new.json
	$(NOECHO) $(ECHO) '         }' >> META_new.json
	$(NOECHO) $(ECHO) '      },' >> META_new.json
	$(NOECHO) $(ECHO) '      "configure" : {' >> META_new.json
	$(NOECHO) $(ECHO) '         "requires" : {' >> META_new.json
	$(NOECHO) $(ECHO) '            "ExtUtils::MakeMaker" : "0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "File::ShareDir::Install" : "0"' >> META_new.json
	$(NOECHO) $(ECHO) '         }' >> META_new.json
	$(NOECHO) $(ECHO) '      },' >> META_new.json
	$(NOECHO) $(ECHO) '      "runtime" : {' >> META_new.json
	$(NOECHO) $(ECHO) '         "requires" : {' >> META_new.json
	$(NOECHO) $(ECHO) '            "Archive::Tar" : "3.10",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Archive::Zip" : "1.61",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Capture::Tiny" : "0.24",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Compress::Raw::Zlib" : "2.220",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Cpanel::JSON::XS" : "4.80",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Crypt::URandom" : "0.55",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Cwd" : "0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Dancer2" : "v2.3.0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Digest::MD5" : "2.25",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Digest::SHA" : "5.96",' >> META_new.json
	$(NOECHO) $(ECHO) '            "File::Basename" : "0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "File::Find" : "0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "File::Path" : "0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "File::Spec" : "0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "File::Temp" : "0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Filter::Simple" : "0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Getopt::Long" : "0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "HTML::Parser" : "3.84",' >> META_new.json
	$(NOECHO) $(ECHO) '            "HTTP::Date" : "6.08",' >> META_new.json
	$(NOECHO) $(ECHO) '            "HTTP::Parser::XS" : "0.18",' >> META_new.json
	$(NOECHO) $(ECHO) '            "HTTP::Request" : "0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "HTTP::Tiny" : "0.096",' >> META_new.json
	$(NOECHO) $(ECHO) '            "IO::Compress::Gzip" : "2.220",' >> META_new.json
	$(NOECHO) $(ECHO) '            "IO::Uncompress::Gunzip" : "2.220",' >> META_new.json
	$(NOECHO) $(ECHO) '            "JSON::XS" : "4.05",' >> META_new.json
	$(NOECHO) $(ECHO) '            "LWP::Protocol::https" : "6.07",' >> META_new.json
	$(NOECHO) $(ECHO) '            "LWP::UserAgent" : "6.83",' >> META_new.json
	$(NOECHO) $(ECHO) '            "MIME::Base64" : "0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Mozilla::CA" : "20261020",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Net::Cmd" : "3.17",' >> META_new.json
	$(NOECHO) $(ECHO) '            "POSIX" : "0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Plack" : "1.0057",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Pod::Text" : "v6.1.1",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Socket" : "2.041",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Starman" : "0.4019",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Storable" : "3.41",' >> META_new.json
	$(NOECHO) $(ECHO) '            "String::Compare::ConstantTime" : "0.321",' >> META_new.json
	$(NOECHO) $(ECHO) '            "TOML::Parser" : "0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Template" : "3.103",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Time::HiRes" : "0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "URI" : "5.36",' >> META_new.json
	$(NOECHO) $(ECHO) '            "URI::Escape" : "5.36",' >> META_new.json
	$(NOECHO) $(ECHO) '            "XML::Parser" : "2.48",' >> META_new.json
	$(NOECHO) $(ECHO) '            "YAML" : "1.30",' >> META_new.json
	$(NOECHO) $(ECHO) '            "YAML::XS" : "v0.903.0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "perl" : "5.040005",' >> META_new.json
	$(NOECHO) $(ECHO) '            "strict" : "0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "warnings" : "0"' >> META_new.json
	$(NOECHO) $(ECHO) '         }' >> META_new.json
	$(NOECHO) $(ECHO) '      },' >> META_new.json
	$(NOECHO) $(ECHO) '      "test" : {' >> META_new.json
	$(NOECHO) $(ECHO) '         "requires" : {' >> META_new.json
	$(NOECHO) $(ECHO) '            "Devel::Cover" : "0",' >> META_new.json
	$(NOECHO) $(ECHO) '            "Test::Harness" : "3.48"' >> META_new.json
	$(NOECHO) $(ECHO) '         }' >> META_new.json
	$(NOECHO) $(ECHO) '      }' >> META_new.json
	$(NOECHO) $(ECHO) '   },' >> META_new.json
	$(NOECHO) $(ECHO) '   "release_status" : "stable",' >> META_new.json
	$(NOECHO) $(ECHO) '   "resources" : {' >> META_new.json
	$(NOECHO) $(ECHO) '      "homepage" : "https://github.mf/manif3station/developer-dashboard"' >> META_new.json
	$(NOECHO) $(ECHO) '   },' >> META_new.json
	$(NOECHO) $(ECHO) '   "version" : "6.41",' >> META_new.json
	$(NOECHO) $(ECHO) '   "x_serialization_backend" : "JSON::PP version 4.16"' >> META_new.json
	$(NOECHO) $(ECHO) '}' >> META_new.json
	-$(NOECHO) $(MV) META_new.json $(DISTVNAME)/META.json


# --- MakeMaker signature section:
signature :
	cpansign -s


# --- MakeMaker dist_basics section:
distclean :: realclean distcheck
	$(NOECHO) $(NOOP)

distcheck :
	$(PERLRUN) "-MExtUtils::Manifest=fullcheck" -e fullcheck

skipcheck :
	$(PERLRUN) "-MExtUtils::Manifest=skipcheck" -e skipcheck

manifest :
	$(PERLRUN) "-MExtUtils::Manifest=mkmanifest" -e mkmanifest

veryclean : realclean
	$(RM_F) *~ */*~ *.orig */*.orig *.bak */*.bak *.old */*.old



# --- MakeMaker dist_core section:

dist : $(DIST_DEFAULT) $(FIRST_MAKEFILE)
	$(NOECHO) $(ABSPERLRUN) -l -e 'print '\''Warning: Makefile possibly out of date with $(VERSION_FROM)'\''' \
	  -e '    if -e '\''$(VERSION_FROM)'\'' and -M '\''$(VERSION_FROM)'\'' < -M '\''$(FIRST_MAKEFILE)'\'';' --

tardist : $(DISTVNAME).tar$(SUFFIX)
	$(NOECHO) $(NOOP)

uutardist : $(DISTVNAME).tar$(SUFFIX)
	uuencode $(DISTVNAME).tar$(SUFFIX) $(DISTVNAME).tar$(SUFFIX) > $(DISTVNAME).tar$(SUFFIX)_uu
	$(NOECHO) $(ECHO) 'Created $(DISTVNAME).tar$(SUFFIX)_uu'

$(DISTVNAME).tar$(SUFFIX) : distdir
	$(PREOP)
	$(TO_UNIX)
	$(TAR) $(TARFLAGS) $(DISTVNAME).tar $(DISTVNAME)
	$(RM_RF) $(DISTVNAME)
	$(COMPRESS) $(DISTVNAME).tar
	$(NOECHO) $(ECHO) 'Created $(DISTVNAME).tar$(SUFFIX)'
	$(POSTOP)

zipdist : $(DISTVNAME).zip
	$(NOECHO) $(NOOP)

$(DISTVNAME).zip : distdir
	$(PREOP)
	$(ZIP) $(ZIPFLAGS) $(DISTVNAME).zip $(DISTVNAME)
	$(RM_RF) $(DISTVNAME)
	$(NOECHO) $(ECHO) 'Created $(DISTVNAME).zip'
	$(POSTOP)

shdist : distdir
	$(PREOP)
	$(SHAR) $(DISTVNAME) > $(DISTVNAME).shar
	$(RM_RF) $(DISTVNAME)
	$(NOECHO) $(ECHO) 'Created $(DISTVNAME).shar'
	$(POSTOP)


# --- MakeMaker distdir section:
create_distdir :
	$(RM_RF) $(DISTVNAME)
	$(PERLRUN) "-MExtUtils::Manifest=manicopy,maniread" \
		-e "manicopy(maniread(),'$(DISTVNAME)', '$(DIST_CP)');"

distdir : create_distdir distmeta 
	$(NOECHO) $(NOOP)



# --- MakeMaker dist_test section:
disttest : distdir
	cd $(DISTVNAME) && $(ABSPERLRUN) Makefile.PL 
	cd $(DISTVNAME) && $(MAKE) $(PASTHRU)
	cd $(DISTVNAME) && $(MAKE) test $(PASTHRU)



# --- MakeMaker dist_ci section:
ci :
	$(ABSPERLRUN) -MExtUtils::Manifest=maniread -e '@all = sort keys %{ maniread() };' \
	  -e 'print(qq{Executing $(CI) @all\n});' \
	  -e 'system(qq{$(CI) @all}) == 0 or die $$!;' \
	  -e 'print(qq{Executing $(RCS_LABEL) ...\n});' \
	  -e 'system(qq{$(RCS_LABEL) @all}) == 0 or die $$!;' --


# --- MakeMaker distmeta section:
distmeta : create_distdir metafile
	$(NOECHO) cd $(DISTVNAME) && $(ABSPERLRUN) -MExtUtils::Manifest=maniadd -e 'exit unless -e q{META.yml};' \
	  -e 'eval { maniadd({q{META.yml} => q{Module YAML meta-data (added by MakeMaker)}}) }' \
	  -e '    or die "Could not add META.yml to MANIFEST: $${'\''@'\''}"' --
	$(NOECHO) cd $(DISTVNAME) && $(ABSPERLRUN) -MExtUtils::Manifest=maniadd -e 'exit unless -f q{META.json};' \
	  -e 'eval { maniadd({q{META.json} => q{Module JSON meta-data (added by MakeMaker)}}) }' \
	  -e '    or die "Could not add META.json to MANIFEST: $${'\''@'\''}"' --



# --- MakeMaker distsignature section:
distsignature : distmeta
	$(NOECHO) cd $(DISTVNAME) && $(ABSPERLRUN) -MExtUtils::Manifest=maniadd -e 'eval { maniadd({q{SIGNATURE} => q{Public-key signature (added by MakeMaker)}}) }' \
	  -e '    or die "Could not add SIGNATURE to MANIFEST: $${'\''@'\''}"' --
	$(NOECHO) cd $(DISTVNAME) && $(TOUCH) SIGNATURE
	cd $(DISTVNAME) && cpansign -s



# --- MakeMaker install section:

install :: pure_install doc_install
	$(NOECHO) $(NOOP)

install_perl :: pure_perl_install doc_perl_install
	$(NOECHO) $(NOOP)

install_site :: pure_site_install doc_site_install
	$(NOECHO) $(NOOP)

install_vendor :: pure_vendor_install doc_vendor_install
	$(NOECHO) $(NOOP)

pure_install :: pure_$(INSTALLDIRS)_install
	$(NOECHO) $(NOOP)

doc_install :: doc_$(INSTALLDIRS)_install
	$(NOECHO) $(NOOP)

pure__install : pure_site_install
	$(NOECHO) $(ECHO) INSTALLDIRS not defined, defaulting to INSTALLDIRS=site

doc__install : doc_site_install
	$(NOECHO) $(ECHO) INSTALLDIRS not defined, defaulting to INSTALLDIRS=site

pure_perl_install :: all
	$(NOECHO) umask 022; $(MOD_INSTALL) \
		"$(INST_LIB)" "$(DESTINSTALLPRIVLIB)" \
		"$(INST_ARCHLIB)" "$(DESTINSTALLARCHLIB)" \
		"$(INST_BIN)" "$(DESTINSTALLBIN)" \
		"$(INST_SCRIPT)" "$(DESTINSTALLSCRIPT)" \
		"$(INST_MAN1DIR)" "$(DESTINSTALLMAN1DIR)" \
		"$(INST_MAN3DIR)" "$(DESTINSTALLMAN3DIR)"
	$(NOECHO) $(WARN_IF_OLD_PACKLIST) \
		"$(SITEARCHEXP)/auto/$(FULLEXT)"


pure_site_install :: all
	$(NOECHO) umask 02; $(MOD_INSTALL) \
		read "$(SITEARCHEXP)/auto/$(FULLEXT)/.packlist" \
		write "$(DESTINSTALLSITEARCH)/auto/$(FULLEXT)/.packlist" \
		"$(INST_LIB)" "$(DESTINSTALLSITELIB)" \
		"$(INST_ARCHLIB)" "$(DESTINSTALLSITEARCH)" \
		"$(INST_BIN)" "$(DESTINSTALLSITEBIN)" \
		"$(INST_SCRIPT)" "$(DESTINSTALLSITESCRIPT)" \
		"$(INST_MAN1DIR)" "$(DESTINSTALLSITEMAN1DIR)" \
		"$(INST_MAN3DIR)" "$(DESTINSTALLSITEMAN3DIR)"
	$(NOECHO) $(WARN_IF_OLD_PACKLIST) \
		"$(PERL_ARCHLIB)/auto/$(FULLEXT)"

pure_vendor_install :: all
	$(NOECHO) umask 022; $(MOD_INSTALL) \
		"$(INST_LIB)" "$(DESTINSTALLVENDORLIB)" \
		"$(INST_ARCHLIB)" "$(DESTINSTALLVENDORARCH)" \
		"$(INST_BIN)" "$(DESTINSTALLVENDORBIN)" \
		"$(INST_SCRIPT)" "$(DESTINSTALLVENDORSCRIPT)" \
		"$(INST_MAN1DIR)" "$(DESTINSTALLVENDORMAN1DIR)" \
		"$(INST_MAN3DIR)" "$(DESTINSTALLVENDORMAN3DIR)"


doc_perl_install :: all

doc_site_install :: all
	$(NOECHO) $(ECHO) Appending installation info to "$(DESTINSTALLSITEARCH)/perllocal.pod"
	-$(NOECHO) umask 02; $(MKPATH) "$(DESTINSTALLSITEARCH)"
	-$(NOECHO) umask 02; $(DOC_INSTALL) \
		"Module" "$(NAME)" \
		"installed into" "$(INSTALLSITELIB)" \
		LINKTYPE "$(LINKTYPE)" \
		VERSION "$(VERSION)" \
		EXE_FILES "$(EXE_FILES)" \
		>> "$(DESTINSTALLSITEARCH)/perllocal.pod"

doc_vendor_install :: all


uninstall :: uninstall_from_$(INSTALLDIRS)dirs
	$(NOECHO) $(NOOP)

uninstall_from_perldirs ::

uninstall_from_sitedirs ::
	$(NOECHO) $(UNINSTALL) "$(SITEARCHEXP)/auto/$(FULLEXT)/.packlist"

uninstall_from_vendordirs ::


# --- MakeMaker force section:
# Phony target to force checking subdirectories.
FORCE :
	$(NOECHO) $(NOOP)


# --- MakeMaker perldepend section:
PERL_HDRS = \
        $(PERL_INCDEP)/EXTERN.h            \
        $(PERL_INCDEP)/INTERN.h            \
        $(PERL_INCDEP)/XSUB.h            \
        $(PERL_INCDEP)/av.h            \
        $(PERL_INCDEP)/bitcount.h            \
        $(PERL_INCDEP)/charclass_invlists.h            \
        $(PERL_INCDEP)/config.h            \
        $(PERL_INCDEP)/cop.h            \
        $(PERL_INCDEP)/cv.h            \
        $(PERL_INCDEP)/dosish.h            \
        $(PERL_INCDEP)/ebcdic_tables.h            \
        $(PERL_INCDEP)/embed.h            \
        $(PERL_INCDEP)/embedvar.h            \
        $(PERL_INCDEP)/fakesdio.h            \
        $(PERL_INCDEP)/feature.h            \
        $(PERL_INCDEP)/form.h            \
        $(PERL_INCDEP)/git_version.h            \
        $(PERL_INCDEP)/gv.h            \
        $(PERL_INCDEP)/handy.h            \
        $(PERL_INCDEP)/hv.h            \
        $(PERL_INCDEP)/hv_func.h            \
        $(PERL_INCDEP)/hv_macro.h            \
        $(PERL_INCDEP)/inline.h            \
        $(PERL_INCDEP)/intrpvar.h            \
        $(PERL_INCDEP)/invlist_inline.h            \
        $(PERL_INCDEP)/iperlsys.h            \
        $(PERL_INCDEP)/keywords.h            \
        $(PERL_INCDEP)/l1_char_class_tab.h            \
        $(PERL_INCDEP)/malloc_ctl.h            \
        $(PERL_INCDEP)/metaconfig.h            \
        $(PERL_INCDEP)/mg.h            \
        $(PERL_INCDEP)/mg_data.h            \
        $(PERL_INCDEP)/mg_raw.h            \
        $(PERL_INCDEP)/mg_vtable.h            \
        $(PERL_INCDEP)/mydtrace.h            \
        $(PERL_INCDEP)/nostdio.h            \
        $(PERL_INCDEP)/op.h            \
        $(PERL_INCDEP)/op_reg_common.h            \
        $(PERL_INCDEP)/opcode.h            \
        $(PERL_INCDEP)/opnames.h            \
        $(PERL_INCDEP)/overload.h            \
        $(PERL_INCDEP)/pad.h            \
        $(PERL_INCDEP)/parser.h            \
        $(PERL_INCDEP)/patchlevel-debian.h            \
        $(PERL_INCDEP)/patchlevel.h            \
        $(PERL_INCDEP)/perl.h            \
        $(PERL_INCDEP)/perl_inc_macro.h            \
        $(PERL_INCDEP)/perl_langinfo.h            \
        $(PERL_INCDEP)/perl_siphash.h            \
        $(PERL_INCDEP)/perlapi.h            \
        $(PERL_INCDEP)/perlio.h            \
        $(PERL_INCDEP)/perliol.h            \
        $(PERL_INCDEP)/perlsdio.h            \
        $(PERL_INCDEP)/perlstatic.h            \
        $(PERL_INCDEP)/perlvars.h            \
        $(PERL_INCDEP)/perly.h            \
        $(PERL_INCDEP)/pp.h            \
        $(PERL_INCDEP)/pp_proto.h            \
        $(PERL_INCDEP)/proto.h            \
        $(PERL_INCDEP)/reentr.h            \
        $(PERL_INCDEP)/regcharclass.h            \
        $(PERL_INCDEP)/regcomp.h            \
        $(PERL_INCDEP)/regcomp_internal.h            \
        $(PERL_INCDEP)/regexp.h            \
        $(PERL_INCDEP)/reginline.h            \
        $(PERL_INCDEP)/regnodes.h            \
        $(PERL_INCDEP)/sbox32_hash.h            \
        $(PERL_INCDEP)/scope.h            \
        $(PERL_INCDEP)/scope_types.h            \
        $(PERL_INCDEP)/sv.h            \
        $(PERL_INCDEP)/sv_inline.h            \
        $(PERL_INCDEP)/thread.h            \
        $(PERL_INCDEP)/time64.h            \
        $(PERL_INCDEP)/time64_config.h            \
        $(PERL_INCDEP)/uconfig.h            \
        $(PERL_INCDEP)/uni_keywords.h            \
        $(PERL_INCDEP)/unicode_constants.h            \
        $(PERL_INCDEP)/unixish.h            \
        $(PERL_INCDEP)/utf8.h            \
        $(PERL_INCDEP)/utfebcdic.h            \
        $(PERL_INCDEP)/util.h            \
        $(PERL_INCDEP)/uudmap.h            \
        $(PERL_INCDEP)/vutil.h            \
        $(PERL_INCDEP)/warnings.h            \
        $(PERL_INCDEP)/zaphod32_hash.h            

$(OBJECT) : $(PERL_HDRS)

xlib/HtmlEscape.c : $(XSUBPPDEPS)


# --- MakeMaker makefile section:

$(OBJECT) : $(FIRST_MAKEFILE)

# We take a very conservative approach here, but it's worth it.
# We move Makefile to Makefile.old here to avoid gnu make looping.
$(FIRST_MAKEFILE) : Makefile.PL $(CONFIGDEP)
	$(NOECHO) $(ECHO) "Makefile out-of-date with respect to $?"
	$(NOECHO) $(ECHO) "Cleaning current config before rebuilding Makefile..."
	-$(NOECHO) $(RM_F) $(MAKEFILE_OLD)
	-$(NOECHO) $(MV)   $(FIRST_MAKEFILE) $(MAKEFILE_OLD)
	- $(MAKE) $(USEMAKEFILE) $(MAKEFILE_OLD) clean $(DEV_NULL)
	$(PERLRUN) Makefile.PL 
	$(NOECHO) $(ECHO) "==> Your Makefile has been rebuilt. <=="
	$(NOECHO) $(ECHO) "==> Please rerun the $(MAKE) command.  <=="
	$(FALSE)



# --- MakeMaker staticmake section:

# --- MakeMaker makeaperl section ---
MAP_TARGET    = perl
FULLPERL      = "/usr/bin/perl"
MAP_PERLINC   = "-Iblib/arch" "-Iblib/lib" "-I/usr/lib/x86_64-linux-gnu/perl/5.38" "-I/usr/share/perl/5.38"

$(MAP_TARGET) :: $(MAKE_APERL_FILE)
	$(MAKE) $(USEMAKEFILE) $(MAKE_APERL_FILE) $@

$(MAKE_APERL_FILE) : static $(FIRST_MAKEFILE) pm_to_blib
	$(NOECHO) $(ECHO) Writing \"$(MAKE_APERL_FILE)\" for this $(MAP_TARGET)
	$(NOECHO) $(PERLRUNINST) \
		Makefile.PL DIR="" \
		MAKEFILE=$(MAKE_APERL_FILE) LINKTYPE=static \
		MAKEAPERL=1 NORECURS=1 CCCDLFLAGS=


# --- MakeMaker test section:
TEST_VERBOSE=0
TEST_TYPE=test_$(LINKTYPE)
TEST_FILE = test.pl
TEST_FILES = t/*.t
TESTDB_SW = -d

testdb :: testdb_$(LINKTYPE)
	$(NOECHO) $(NOOP)

test :: $(TEST_TYPE)
	$(NOECHO) $(NOOP)

# Occasionally we may face this degenerate target:
test_ : test_dynamic
	$(NOECHO) $(NOOP)

subdirs-test_dynamic :: dynamic pure_all

test_dynamic :: subdirs-test_dynamic
	PERL_DL_NONLAZY=1 $(FULLPERLRUN) "-MExtUtils::Command::MM" "-MTest::Harness" "-e" "undef *Test::Harness::Switches; test_harness($(TEST_VERBOSE), '$(INST_LIB)', '$(INST_ARCHLIB)')" $(TEST_FILES)

testdb_dynamic :: dynamic pure_all
	PERL_DL_NONLAZY=1 $(FULLPERLRUN) $(TESTDB_SW) "-I$(INST_LIB)" "-I$(INST_ARCHLIB)" $(TEST_FILE)

subdirs-test_static :: static pure_all

test_static :: subdirs-test_static $(MAP_TARGET)
	PERL_DL_NONLAZY=1 "/home/hatch/workspace/d2/peter/developer-dashboard/$(MAP_TARGET)" $(MAP_PERLINC) "-MExtUtils::Command::MM" "-MTest::Harness" "-e" "undef *Test::Harness::Switches; test_harness($(TEST_VERBOSE), '$(INST_LIB)', '$(INST_ARCHLIB)')" $(TEST_FILES)

testdb_static :: static pure_all $(MAP_TARGET)
	PERL_DL_NONLAZY=1 "/home/hatch/workspace/d2/peter/developer-dashboard/$(MAP_TARGET)" $(MAP_PERLINC) "-I$(INST_LIB)" "-I$(INST_ARCHLIB)" $(TEST_FILE)



# --- MakeMaker ppd section:
# Creates a PPD (Perl Package Description) for a binary distribution.
ppd :
	$(NOECHO) $(ECHO) '<SOFTPKG NAME="Developer-Dashboard" VERSION="6.41">' > Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '    <ABSTRACT>Project-neutral local developer dashboard runtime</ABSTRACT>' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '    <AUTHOR>Developer Dashboard Contributors</AUTHOR>' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '    <IMPLEMENTATION>' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <PERLCORE VERSION="5,040005,0,0" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Archive::Tar" VERSION="3.10" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Archive::Zip" VERSION="1.61" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Capture::Tiny" VERSION="0.24" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Compress::Raw::Zlib" VERSION="2.220" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Cpanel::JSON::XS" VERSION="4.80" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Crypt::URandom" VERSION="0.55" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Cwd::" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Dancer2::" VERSION="v2.3.0" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Digest::MD5" VERSION="2.25" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Digest::SHA" VERSION="5.96" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="File::Basename" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="File::Find" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="File::Path" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="File::Spec" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="File::Temp" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Filter::Simple" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Getopt::Long" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="HTML::Parser" VERSION="3.84" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="HTTP::Date" VERSION="6.08" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="HTTP::Parser::XS" VERSION="0.18" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="HTTP::Request" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="HTTP::Tiny" VERSION="0.096" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="IO::Compress::Gzip" VERSION="2.220" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="IO::Uncompress::Gunzip" VERSION="2.220" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="JSON::XS" VERSION="4.05" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="LWP::Protocol::https" VERSION="6.07" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="LWP::UserAgent" VERSION="6.83" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="MIME::Base64" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Mozilla::CA" VERSION="20261020" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Net::Cmd" VERSION="3.17" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="POSIX::" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Plack::" VERSION="1.0057" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Pod::Text" VERSION="v6.1.1" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Socket::" VERSION="2.041" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Starman::" VERSION="0.4019" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Storable::" VERSION="3.41" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="String::Compare::ConstantTime" VERSION="0.321" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="TOML::Parser" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Template::" VERSION="3.103" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="Time::HiRes" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="URI::" VERSION="5.36" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="URI::Escape" VERSION="5.36" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="XML::Parser" VERSION="2.48" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="YAML::" VERSION="1.30" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="YAML::XS" VERSION="v0.903.0" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="strict::" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <REQUIRE NAME="warnings::" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <ARCHITECTURE NAME="x86_64-linux-gnu-thread-multi-5.38" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '        <CODEBASE HREF="" />' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '    </IMPLEMENTATION>' >> Developer-Dashboard.ppd
	$(NOECHO) $(ECHO) '</SOFTPKG>' >> Developer-Dashboard.ppd


# --- MakeMaker pm_to_blib section:

pm_to_blib : $(FIRST_MAKEFILE) $(TO_INST_PM)
	$(NOECHO) $(ABSPERLRUN) -MExtUtils::Install -e 'pm_to_blib({@ARGV}, '\''$(INST_LIB)/auto'\'', q[$(PM_FILTER)], '\''$(PERM_DIR)'\'')' -- \
	  'CONTRIBUTING.pod' '$(INST_LIB)/Developer/CONTRIBUTING.pod' \
	  'SECURITY.pod' '$(INST_LIB)/Developer/SECURITY.pod' \
	  'lib/Developer/Dashboard.pm' 'blib/lib/Developer/Dashboard.pm' \
	  'lib/Developer/Dashboard/ActionRunner.pm' 'blib/lib/Developer/Dashboard/ActionRunner.pm' \
	  'lib/Developer/Dashboard/Auth.pm' 'blib/lib/Developer/Dashboard/Auth.pm' \
	  'lib/Developer/Dashboard/CLI/API.pm' 'blib/lib/Developer/Dashboard/CLI/API.pm' \
	  'lib/Developer/Dashboard/CLI/Ask.pm' 'blib/lib/Developer/Dashboard/CLI/Ask.pm' \
	  'lib/Developer/Dashboard/CLI/Complete.pm' 'blib/lib/Developer/Dashboard/CLI/Complete.pm' \
	  'lib/Developer/Dashboard/CLI/Files.pm' 'blib/lib/Developer/Dashboard/CLI/Files.pm' \
	  'lib/Developer/Dashboard/CLI/Help.pm' 'blib/lib/Developer/Dashboard/CLI/Help.pm' \
	  'lib/Developer/Dashboard/CLI/OpenFile.pm' 'blib/lib/Developer/Dashboard/CLI/OpenFile.pm' \
	  'lib/Developer/Dashboard/CLI/OpenFileChooser.pm' 'blib/lib/Developer/Dashboard/CLI/OpenFileChooser.pm' \
	  'lib/Developer/Dashboard/CLI/OpenFileGrep.pm' 'blib/lib/Developer/Dashboard/CLI/OpenFileGrep.pm' \
	  'lib/Developer/Dashboard/CLI/OpenFileJavaSource.pm' 'blib/lib/Developer/Dashboard/CLI/OpenFileJavaSource.pm' \
	  'lib/Developer/Dashboard/CLI/OpenFileRg.pm' 'blib/lib/Developer/Dashboard/CLI/OpenFileRg.pm' \
	  'lib/Developer/Dashboard/CLI/OpenFileUtil.pm' 'blib/lib/Developer/Dashboard/CLI/OpenFileUtil.pm' \
	  'lib/Developer/Dashboard/CLI/Paths.pm' 'blib/lib/Developer/Dashboard/CLI/Paths.pm' \
	  'lib/Developer/Dashboard/CLI/Progress.pm' 'blib/lib/Developer/Dashboard/CLI/Progress.pm' \
	  'lib/Developer/Dashboard/CLI/Query.pm' 'blib/lib/Developer/Dashboard/CLI/Query.pm' \
	  'lib/Developer/Dashboard/CLI/RuntimeControl.pm' 'blib/lib/Developer/Dashboard/CLI/RuntimeControl.pm' \
	  'lib/Developer/Dashboard/CLI/SeededPages.pm' 'blib/lib/Developer/Dashboard/CLI/SeededPages.pm' \
	  'lib/Developer/Dashboard/CLI/Skills.pm' 'blib/lib/Developer/Dashboard/CLI/Skills.pm' \
	  'lib/Developer/Dashboard/CLI/Source.pm' 'blib/lib/Developer/Dashboard/CLI/Source.pm' \
	  'lib/Developer/Dashboard/CLI/Suggest.pm' 'blib/lib/Developer/Dashboard/CLI/Suggest.pm' \
	  'lib/Developer/Dashboard/CLI/TableHelpers.pm' 'blib/lib/Developer/Dashboard/CLI/TableHelpers.pm' \
	  'lib/Developer/Dashboard/CLI/Ticket.pm' 'blib/lib/Developer/Dashboard/CLI/Ticket.pm' \
	  'lib/Developer/Dashboard/CLI/Upgrade.pm' 'blib/lib/Developer/Dashboard/CLI/Upgrade.pm' \
	  'lib/Developer/Dashboard/CLI/Which.pm' 'blib/lib/Developer/Dashboard/CLI/Which.pm' \
	  'lib/Developer/Dashboard/Codec.pm' 'blib/lib/Developer/Dashboard/Codec.pm' \
	  'lib/Developer/Dashboard/Collector.pm' 'blib/lib/Developer/Dashboard/Collector.pm' 
	$(NOECHO) $(ABSPERLRUN) -MExtUtils::Install -e 'pm_to_blib({@ARGV}, '\''$(INST_LIB)/auto'\'', q[$(PM_FILTER)], '\''$(PERM_DIR)'\'')' -- \
	  'lib/Developer/Dashboard/CollectorRunner.pm' 'blib/lib/Developer/Dashboard/CollectorRunner.pm' \
	  'lib/Developer/Dashboard/CommandRunner.pm' 'blib/lib/Developer/Dashboard/CommandRunner.pm' \
	  'lib/Developer/Dashboard/Config.pm' 'blib/lib/Developer/Dashboard/Config.pm' \
	  'lib/Developer/Dashboard/CronSchedule.pm' 'blib/lib/Developer/Dashboard/CronSchedule.pm' \
	  'lib/Developer/Dashboard/Crypto/PBKDF2.pm' 'blib/lib/Developer/Dashboard/Crypto/PBKDF2.pm' \
	  'lib/Developer/Dashboard/DataHelper.pm' 'blib/lib/Developer/Dashboard/DataHelper.pm' \
	  'lib/Developer/Dashboard/DirEntries.pm' 'blib/lib/Developer/Dashboard/DirEntries.pm' \
	  'lib/Developer/Dashboard/DockerCompose.pm' 'blib/lib/Developer/Dashboard/DockerCompose.pm' \
	  'lib/Developer/Dashboard/Doctor.pm' 'blib/lib/Developer/Dashboard/Doctor.pm' \
	  'lib/Developer/Dashboard/EnvAudit.pm' 'blib/lib/Developer/Dashboard/EnvAudit.pm' \
	  'lib/Developer/Dashboard/EnvInclude.pm' 'blib/lib/Developer/Dashboard/EnvInclude.pm' \
	  'lib/Developer/Dashboard/EnvLoader.pm' 'blib/lib/Developer/Dashboard/EnvLoader.pm' \
	  'lib/Developer/Dashboard/File.pm' 'blib/lib/Developer/Dashboard/File.pm' \
	  'lib/Developer/Dashboard/FileRegistry.pm' 'blib/lib/Developer/Dashboard/FileRegistry.pm' \
	  'lib/Developer/Dashboard/FileSlurp.pm' 'blib/lib/Developer/Dashboard/FileSlurp.pm' \
	  'lib/Developer/Dashboard/Folder.pm' 'blib/lib/Developer/Dashboard/Folder.pm' \
	  'lib/Developer/Dashboard/GoRoutine.pm' 'blib/lib/Developer/Dashboard/GoRoutine.pm' \
	  'lib/Developer/Dashboard/Guide/Access.pod' 'blib/lib/Developer/Dashboard/Guide/Access.pod' \
	  'lib/Developer/Dashboard/Guide/Collectors.pod' 'blib/lib/Developer/Dashboard/Guide/Collectors.pod' \
	  'lib/Developer/Dashboard/Guide/Docker.pod' 'blib/lib/Developer/Dashboard/Guide/Docker.pod' \
	  'lib/Developer/Dashboard/Guide/Embedding.pod' 'blib/lib/Developer/Dashboard/Guide/Embedding.pod' \
	  'lib/Developer/Dashboard/Guide/EnvFiles.pod' 'blib/lib/Developer/Dashboard/Guide/EnvFiles.pod' \
	  'lib/Developer/Dashboard/Guide/FAQ.pod' 'blib/lib/Developer/Dashboard/Guide/FAQ.pod' \
	  'lib/Developer/Dashboard/Guide/Features.pod' 'blib/lib/Developer/Dashboard/Guide/Features.pod' \
	  'lib/Developer/Dashboard/Guide/Maintainer.pod' 'blib/lib/Developer/Dashboard/Guide/Maintainer.pod' \
	  'lib/Developer/Dashboard/Guide/Namespacing.pod' 'blib/lib/Developer/Dashboard/Guide/Namespacing.pod' \
	  'lib/Developer/Dashboard/Guide/Pages.pod' 'blib/lib/Developer/Dashboard/Guide/Pages.pod' \
	  'lib/Developer/Dashboard/Guide/Prompt.pod' 'blib/lib/Developer/Dashboard/Guide/Prompt.pod' \
	  'lib/Developer/Dashboard/Guide/Runtime.pod' 'blib/lib/Developer/Dashboard/Guide/Runtime.pod' 
	$(NOECHO) $(ABSPERLRUN) -MExtUtils::Install -e 'pm_to_blib({@ARGV}, '\''$(INST_LIB)/auto'\'', q[$(PM_FILTER)], '\''$(PERM_DIR)'\'')' -- \
	  'lib/Developer/Dashboard/Guide/Skills.pod' 'blib/lib/Developer/Dashboard/Guide/Skills.pod' \
	  'lib/Developer/Dashboard/Guide/WebSocket.pod' 'blib/lib/Developer/Dashboard/Guide/WebSocket.pod' \
	  'lib/Developer/Dashboard/Handle.pm' 'blib/lib/Developer/Dashboard/Handle.pm' \
	  'lib/Developer/Dashboard/Housekeeper.pm' 'blib/lib/Developer/Dashboard/Housekeeper.pm' \
	  'lib/Developer/Dashboard/HtmlEscape.pm' 'blib/lib/Developer/Dashboard/HtmlEscape.pm' \
	  'lib/Developer/Dashboard/IndicatorStore.pm' 'blib/lib/Developer/Dashboard/IndicatorStore.pm' \
	  'lib/Developer/Dashboard/IndicatorStore/Watch.pm' 'blib/lib/Developer/Dashboard/IndicatorStore/Watch.pm' \
	  'lib/Developer/Dashboard/InternalCLI.pm' 'blib/lib/Developer/Dashboard/InternalCLI.pm' \
	  'lib/Developer/Dashboard/IsoTimestamp.pm' 'blib/lib/Developer/Dashboard/IsoTimestamp.pm' \
	  'lib/Developer/Dashboard/JSON.pm' 'blib/lib/Developer/Dashboard/JSON.pm' \
	  'lib/Developer/Dashboard/PageDocument.pm' 'blib/lib/Developer/Dashboard/PageDocument.pm' \
	  'lib/Developer/Dashboard/PageResolver.pm' 'blib/lib/Developer/Dashboard/PageResolver.pm' \
	  'lib/Developer/Dashboard/PageRuntime.pm' 'blib/lib/Developer/Dashboard/PageRuntime.pm' \
	  'lib/Developer/Dashboard/PageRuntime/StreamHandle.pm' 'blib/lib/Developer/Dashboard/PageRuntime/StreamHandle.pm' \
	  'lib/Developer/Dashboard/PageStore.pm' 'blib/lib/Developer/Dashboard/PageStore.pm' \
	  'lib/Developer/Dashboard/PathIdentity.pm' 'blib/lib/Developer/Dashboard/PathIdentity.pm' \
	  'lib/Developer/Dashboard/PathRegistry.pm' 'blib/lib/Developer/Dashboard/PathRegistry.pm' \
	  'lib/Developer/Dashboard/PathsRegistryArg.pm' 'blib/lib/Developer/Dashboard/PathsRegistryArg.pm' \
	  'lib/Developer/Dashboard/PerlEnv.pm' 'blib/lib/Developer/Dashboard/PerlEnv.pm' \
	  'lib/Developer/Dashboard/Platform.pm' 'blib/lib/Developer/Dashboard/Platform.pm' \
	  'lib/Developer/Dashboard/ProcessSupervision.pm' 'blib/lib/Developer/Dashboard/ProcessSupervision.pm' \
	  'lib/Developer/Dashboard/Prompt.pm' 'blib/lib/Developer/Dashboard/Prompt.pm' \
	  'lib/Developer/Dashboard/Runtime/Result.pm' 'blib/lib/Developer/Dashboard/Runtime/Result.pm' \
	  'lib/Developer/Dashboard/RuntimeManager.pm' 'blib/lib/Developer/Dashboard/RuntimeManager.pm' \
	  'lib/Developer/Dashboard/SKILLS.pm' 'blib/lib/Developer/Dashboard/SKILLS.pm' \
	  'lib/Developer/Dashboard/SeedSync.pm' 'blib/lib/Developer/Dashboard/SeedSync.pm' \
	  'lib/Developer/Dashboard/SessionStore.pm' 'blib/lib/Developer/Dashboard/SessionStore.pm' \
	  'lib/Developer/Dashboard/SkillDispatcher.pm' 'blib/lib/Developer/Dashboard/SkillDispatcher.pm' \
	  'lib/Developer/Dashboard/SkillManager.pm' 'blib/lib/Developer/Dashboard/SkillManager.pm' 
	$(NOECHO) $(ABSPERLRUN) -MExtUtils::Install -e 'pm_to_blib({@ARGV}, '\''$(INST_LIB)/auto'\'', q[$(PM_FILTER)], '\''$(PERM_DIR)'\'')' -- \
	  'lib/Developer/Dashboard/StreamDrain.pm' 'blib/lib/Developer/Dashboard/StreamDrain.pm' \
	  'lib/Developer/Dashboard/System/Menu.pm' 'blib/lib/Developer/Dashboard/System/Menu.pm' \
	  'lib/Developer/Dashboard/SystemMenu.pm' 'blib/lib/Developer/Dashboard/SystemMenu.pm' \
	  'lib/Developer/Dashboard/SystemMenu/Runner.pm' 'blib/lib/Developer/Dashboard/SystemMenu/Runner.pm' \
	  'lib/Developer/Dashboard/TextUtils.pm' 'blib/lib/Developer/Dashboard/TextUtils.pm' \
	  'lib/Developer/Dashboard/TimeUtils.pm' 'blib/lib/Developer/Dashboard/TimeUtils.pm' \
	  'lib/Developer/Dashboard/UpdateManager.pm' 'blib/lib/Developer/Dashboard/UpdateManager.pm' \
	  'lib/Developer/Dashboard/Version.pm' 'blib/lib/Developer/Dashboard/Version.pm' \
	  'lib/Developer/Dashboard/Web/App.pm' 'blib/lib/Developer/Dashboard/Web/App.pm' \
	  'lib/Developer/Dashboard/Web/DancerApp.pm' 'blib/lib/Developer/Dashboard/Web/DancerApp.pm' \
	  'lib/Developer/Dashboard/Web/Server.pm' 'blib/lib/Developer/Dashboard/Web/Server.pm' \
	  'lib/Developer/Dashboard/Web/Server/Daemon.pm' 'blib/lib/Developer/Dashboard/Web/Server/Daemon.pm' \
	  'lib/Developer/Dashboard/WebSocket.pm' 'blib/lib/Developer/Dashboard/WebSocket.pm' \
	  'lib/Developer/Dashboard/Zipper.pm' 'blib/lib/Developer/Dashboard/Zipper.pm' 
	$(NOECHO) $(TOUCH) pm_to_blib


# --- MakeMaker selfdocument section:

# here so even if top_targets is overridden, these will still be defined
# gmake will silently still work if any are .PHONY-ed but nmake won't

static ::
	$(NOECHO) $(NOOP)

dynamic ::
	$(NOECHO) $(NOOP)

config ::
	$(NOECHO) $(NOOP)


# --- MakeMaker postamble section:
FULLPERL = $(PERL) .dd-perl5lib-runner.pl

config::
	$(NOECHO) $(ABSPERLRUN) -MExtUtils::Install -e 'pm_to_blib({@ARGV}, '\''$(INST_LIB)'\'')' -- \
	  'share/jenkins/modules-compiled-windows.txt' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/jenkins/modules-compiled-windows.txt' \
	  'share/jenkins/modules-compiled.txt' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/jenkins/modules-compiled.txt' \
	  'share/jenkins/modules-unix.txt' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/jenkins/modules-unix.txt' \
	  'share/jenkins/modules-windows.txt' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/jenkins/modules-windows.txt' \
	  'share/private-cli/_dashboard-core' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/_dashboard-core' \
	  'share/private-cli/action' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/action' \
	  'share/private-cli/api' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/api' \
	  'share/private-cli/ask' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/ask' \
	  'share/private-cli/auth' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/auth' \
	  'share/private-cli/collector' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/collector' \
	  'share/private-cli/complete' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/complete' \
	  'share/private-cli/config' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/config' \
	  'share/private-cli/cpan' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/cpan' \
	  'share/private-cli/csvq' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/csvq' \
	  'share/private-cli/decode' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/decode' \
	  'share/private-cli/docker' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/docker' \
	  'share/private-cli/doctor' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/doctor' \
	  'share/private-cli/encode' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/encode' \
	  'share/private-cli/file' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/file' \
	  'share/private-cli/files' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/files' \
	  'share/private-cli/housekeeper' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/housekeeper' \
	  'share/private-cli/indicator' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/indicator' \
	  'share/private-cli/iniq' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/iniq' \
	  'share/private-cli/init' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/init' \
	  'share/private-cli/jq' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/jq' \
	  'share/private-cli/log' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/log' \
	  'share/private-cli/of' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/of' \
	  'share/private-cli/open-file' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/open-file' \
	  'share/private-cli/page' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/page' 
	$(NOECHO) $(ABSPERLRUN) -MExtUtils::Install -e 'pm_to_blib({@ARGV}, '\''$(INST_LIB)'\'')' -- \
	  'share/private-cli/path' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/path' \
	  'share/private-cli/paths' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/paths' \
	  'share/private-cli/propq' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/propq' \
	  'share/private-cli/ps1' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/ps1' \
	  'share/private-cli/restart' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/restart' \
	  'share/private-cli/serve' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/serve' \
	  'share/private-cli/shell' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/shell' \
	  'share/private-cli/skills' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/skills' \
	  'share/private-cli/source' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/source' \
	  'share/private-cli/stop' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/stop' \
	  'share/private-cli/tomq' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/tomq' \
	  'share/private-cli/upgrade' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/upgrade' \
	  'share/private-cli/which' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/which' \
	  'share/private-cli/workspace' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/workspace' \
	  'share/private-cli/xmlq' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/xmlq' \
	  'share/private-cli/yq' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/private-cli/yq' \
	  'share/public/js/jquery-4.0.0.min.js' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/public/js/jquery-4.0.0.min.js' \
	  'share/public/others/favicon.ico' '$(INST_LIB)/auto/share/dist/$(DISTNAME)/public/others/favicon.ico' 
xlib/HtmlEscape$(OBJ_EXT) : xlib/HtmlEscape.c
	$(CCCMD) $(CCCDLFLAGS) "-I$(PERL_INC)" $(PASTHRU_DEFINE) $(DEFINE) -o $@ xlib/HtmlEscape.c
.PHONY: clean-local-perl5lib-runner
clean :: clean-local-perl5lib-runner

clean-local-perl5lib-runner:
	$(RM_F) .dd-perl5lib-runner.pl

.PHONY: install pure_install install-private-cli-tools
install ::
	$(NOECHO) $(PERL) -e "1;"

pure_install :: install-private-cli-tools

install-private-cli-tools :
	$(NOECHO) $(PERL) -e 'use File::Copy; use File::Path qw(make_path); use File::Spec; my $$home = $$ENV{HOME} || $$ENV{USERPROFILE} || eval { (getpwuid($$>))[7] } || die "Unable to resolve a home directory for the private CLI helper staging\n"; my $$cli_dir = File::Spec->catdir($$home, ".developer-dashboard", "cli"); make_path($$cli_dir) unless -d $$cli_dir; for my $$cmd (qw(_dashboard-core jq yq tomq propq iniq csvq xmlq of open-file workspace file files path paths ps1 encode decode indicator collector config auth api ask init cpan page action docker serve stop restart log shell doctor housekeeper skills which upgrade complete)) { my $$src = File::Spec->catfile("share", "private-cli", $$cmd); my $$dst = File::Spec->catfile($$cli_dir, $$cmd); if (-f $$src) { File::Copy::copy($$src, $$dst) or warn "Failed to copy $$src to $$dst: $$!"; chmod(0755, $$dst); print "Installed $$cmd to $$cli_dir\n"; } }'


# End.
