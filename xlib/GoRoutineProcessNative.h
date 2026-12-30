#ifndef DEVELOPER_DASHBOARD_GOROUTINE_PROCESS_NATIVE_H
#define DEVELOPER_DASHBOARD_GOROUTINE_PROCESS_NATIVE_H

#include <stdlib.h>
#include <string.h>
#include <limits.h>
#ifdef _WIN32
#  include <windows.h>
#  include <io.h>
#  include <fcntl.h>
#else
#  include <spawn.h>
#  include <sys/types.h>
#  include <sys/wait.h>
#  include <signal.h>
#  include <errno.h>
#  include <fcntl.h>
#  include <poll.h>
#  include <unistd.h>
#  include <stdio.h>
#  include <dirent.h>
#  include <sys/ioctl.h>
#  ifdef __linux__
#    include <sys/syscall.h>
#  endif
extern char **environ;
#endif

static const char *dd_option_text(pTHX_ HV *options, const char *name) {
    SV **slot = hv_fetch(options, name, (I32)strlen(name), 0);
    if (slot == NULL || !SvOK(*slot)) return NULL;
    if (SvROK(*slot)) croak("GoRoutine process option '%s' must be a scalar", name);
    STRLEN len = 0;
    const char *text = SvPVbyte(*slot, len);
    if (memchr(text, '\0', len) != NULL)
        croak("GoRoutine process option '%s' contains a NUL byte", name);
    return text;
}

static int dd_option_flag(pTHX_ HV *options, const char *name) {
    SV **slot = hv_fetch(options, name, (I32)strlen(name), 0);
    if (slot == NULL || !SvOK(*slot)) return 0;
    if (SvROK(*slot)) croak("GoRoutine process option '%s' must be a scalar", name);
    return SvTRUE(*slot) ? 1 : 0;
}

/* The stdin pipe registry (issue 272 part 1): when a spawn
   takes the stdin_pipe option, the parent keeps the pipe's
   write end, held here against the child's pid, so the caller
   can write to the child's stdin after spawn and close the end
   to deliver end of input. The write end is created
   non-inheritable (and close-on-exec on POSIX), so no child
   ever inherits another producer's write end. The lock is a
   statically initialised mutex on both platforms, because
   spawns and writes can arrive from more than one engine
   routine. An entry carries a reference count: a writer
   acquires the entry and writes against it while the count
   holds the end open, and the close call unlinks the entry
   and closes the end at once only when no writer holds it -
   otherwise the last release closes it. An end can therefore
   never be closed, or its descriptor reused, under an
   in-flight write. */
#ifdef _WIN32
typedef HANDLE dd_stdin_end;
static SRWLOCK dd_stdin_lock = SRWLOCK_INIT;
#  define DD_STDIN_LOCK AcquireSRWLockExclusive(&dd_stdin_lock)
#  define DD_STDIN_UNLOCK ReleaseSRWLockExclusive(&dd_stdin_lock)
#else
typedef int dd_stdin_end;
#  include <pthread.h>
static pthread_mutex_t dd_stdin_lock = PTHREAD_MUTEX_INITIALIZER;
#  define DD_STDIN_LOCK pthread_mutex_lock(&dd_stdin_lock)
#  define DD_STDIN_UNLOCK pthread_mutex_unlock(&dd_stdin_lock)
#endif

typedef struct dd_stdin_entry {
    UV pid;
    dd_stdin_end end;
    long refs;
    int closing;
    struct dd_stdin_entry *next;
} dd_stdin_entry;

static dd_stdin_entry *dd_stdin_entries = NULL;

static void dd_stdin_close_end(dd_stdin_end end) {
#ifdef _WIN32
    CloseHandle(end);
#else
    close(end);
#endif
}

static void dd_stdin_register(UV pid, dd_stdin_end end) {
    dd_stdin_entry *entry = (dd_stdin_entry *)malloc(sizeof(dd_stdin_entry));
    if (entry == NULL) {
        dd_stdin_close_end(end);
        croak("out of memory registering a GoRoutine stdin pipe");
    }
    entry->pid = pid;
    entry->end = end;
    entry->refs = 0;
    entry->closing = 0;
    DD_STDIN_LOCK;
    entry->next = dd_stdin_entries;
    dd_stdin_entries = entry;
    DD_STDIN_UNLOCK;
}

static dd_stdin_entry *dd_stdin_acquire(UV pid) {
    dd_stdin_entry *found = NULL;
    DD_STDIN_LOCK;
    for (dd_stdin_entry *entry = dd_stdin_entries; entry != NULL; entry = entry->next) {
        if (entry->pid == pid) { entry->refs++; found = entry; break; }
    }
    DD_STDIN_UNLOCK;
    return found;
}

static void dd_stdin_release(dd_stdin_entry *entry) {
    int close_now = 0;
    DD_STDIN_LOCK;
    entry->refs--;
    if (entry->refs == 0 && entry->closing) close_now = 1;
    DD_STDIN_UNLOCK;
    if (close_now) {
        dd_stdin_close_end(entry->end);
        free(entry);
    }
}

/* Whether this process's stdin pipe has reached parent-closed EOF. The
 * companion loop polls this between bounded socket slices so a parent crash
 * releases the listener without a signal or a TCP control endpoint. A closed
 * or invalid POSIX control descriptor is terminal EOF; unexpected post-startup
 * bytes are rejected on both platforms, and POSIX checks readable bytes before
 * a hangup or poll error can count as EOF. */
static int dd_stdin_eof(pTHX) {
#ifdef _WIN32
    HANDLE input = GetStdHandle(STD_INPUT_HANDLE);
    DWORD available = 0;
    if (input == NULL || input == INVALID_HANDLE_VALUE)
        croak("unable to inspect WebSocket companion control pipe: no stdin handle");
    if (PeekNamedPipe(input, NULL, 0, NULL, &available, NULL)) {
        if (available > 0)
            croak("unexpected data on WebSocket companion control pipe after startup");
        return 0;
    }
    DWORD error = GetLastError();
    if (error == ERROR_BROKEN_PIPE || error == ERROR_PIPE_NOT_CONNECTED) return 1;
    croak("unable to inspect WebSocket companion control pipe (Windows error %lu)",
          (unsigned long)error);
#else
    struct pollfd descriptor;
    descriptor.fd = STDIN_FILENO;
    descriptor.events = POLLIN | POLLHUP | POLLERR | POLLNVAL;
    descriptor.revents = 0;
    int result = poll(&descriptor, 1, 0);
    if (result < 0) {
        if (errno == EINTR) return 0;
        croak("unable to inspect WebSocket companion control pipe: %s", strerror(errno));
    }
    if (result == 0) return 0;
    if (descriptor.revents & POLLNVAL) return 1;
    if (descriptor.revents & POLLIN) {
        int available = 0;
        if (ioctl(STDIN_FILENO, FIONREAD, &available) < 0)
            croak("unable to inspect WebSocket companion control pipe bytes: %s", strerror(errno));
        if (available > 0)
            croak("unexpected data on WebSocket companion control pipe after startup");
        return 1;
    }
    if (descriptor.revents & (POLLERR | POLLHUP)) return 1;
    return 0;
#endif
}

static int dd_stdin_close(UV pid) {
    int found = 0;
    int close_now = 0;
    dd_stdin_end end = (dd_stdin_end)0;
    DD_STDIN_LOCK;
    dd_stdin_entry **link = &dd_stdin_entries;
    while (*link != NULL) {
        if ((*link)->pid == pid) {
            dd_stdin_entry *entry = *link;
            *link = entry->next;
            entry->closing = 1;
            end = entry->end;
            if (entry->refs == 0) {
                free(entry);
                close_now = 1;
            }
            found = 1;
            break;
        }
        link = &(*link)->next;
    }
    DD_STDIN_UNLOCK;
    if (close_now) dd_stdin_close_end(end);
    return found;
}

#ifdef _WIN32
/* The Windows child registry retains each process handle until the
   child is reaped or released. For a job_object spawn, the entry
   also owns its Job Object, whose KILL_ON_JOB_CLOSE rule ends any
   remaining process tree. This retains a fast child's exit status
   before the Perl wrapper gets control again. */
static SRWLOCK dd_job_lock = SRWLOCK_INIT;

typedef struct dd_job_entry {
    UV pid;
    HANDLE job;
    HANDLE process;
    struct dd_job_entry *next;
} dd_job_entry;

static dd_job_entry *dd_job_entries = NULL;

/* Registers a child process handle and optional job against its pid.
   Returns 0 on allocation failure WITHOUT croaking: the caller is
   mid-spawn with open handles standing, and a croak
   here would longjmp past the spawn function's cleanup and leak
   the lot - the caller runs its terminate-and-close sequence
   and propagates the error itself (Q's finding on PR 323). */
static int dd_job_register(UV pid, HANDLE job, HANDLE process) {
    dd_job_entry *entry = (dd_job_entry *)malloc(sizeof(dd_job_entry));
    if (entry == NULL) return 0;
    entry->pid = pid;
    entry->job = job;
    entry->process = process;
    AcquireSRWLockExclusive(&dd_job_lock);
    entry->next = dd_job_entries;
    dd_job_entries = entry;
    ReleaseSRWLockExclusive(&dd_job_lock);
    return 1;
}

static int dd_job_terminate(UV pid, DWORD code) {
    int terminated = 0;
    AcquireSRWLockExclusive(&dd_job_lock);
    for (dd_job_entry *entry = dd_job_entries; entry != NULL; entry = entry->next) {
        if (entry->pid == pid) {
            /* The lock is held across the call on purpose: the
               handle is borrowed from the registry, and releasing
               first would let dd_job_close unlink and close it -
               the call would then act on a closed, possibly
               recycled handle. TerminateJobObject does not block,
               and the lock is a leaf held elsewhere only for list
               surgery. */
            if (entry->job != NULL)
                terminated = TerminateJobObject(entry->job, code) ? 1 : 0;
            break;
        }
    }
    ReleaseSRWLockExclusive(&dd_job_lock);
    return terminated;
}

static int dd_job_close(UV pid) {
    HANDLE job = NULL;
    HANDLE process = NULL;
    int found = 0;
    AcquireSRWLockExclusive(&dd_job_lock);
    dd_job_entry **link = &dd_job_entries;
    while (*link != NULL) {
        if ((*link)->pid == pid) {
            dd_job_entry *entry = *link;
            *link = entry->next;
            job = entry->job;
            process = entry->process;
            found = 1;
            free(entry);
            break;
        }
        link = &(*link)->next;
    }
    ReleaseSRWLockExclusive(&dd_job_lock);
    if (job != NULL) CloseHandle(job);
    if (process != NULL) CloseHandle(process);
    return found;
}

/* dd_job_close_job(pid)
   Closes only the Job Object for a registered child. Input: process id.
   Output: 1 when a Job Object was closed, or 0 when no job was registered.
   The process entry and handle remain registered for status reads/collection. */
static int dd_job_close_job(UV pid) {
    HANDLE job = NULL;
    AcquireSRWLockExclusive(&dd_job_lock);
    for (dd_job_entry *entry = dd_job_entries; entry != NULL; entry = entry->next) {
        if (entry->pid == pid) {
            job = entry->job;
            entry->job = NULL;
            break;
        }
    }
    ReleaseSRWLockExclusive(&dd_job_lock);
    if (job != NULL) CloseHandle(job);
    return job != NULL ? 1 : 0;
}

/* Reads a completed registered child's exit code without waiting.
   Returns 1 for a known code, 0 for an unregistered or still-running
   child, and -1 when a Windows API call fails. */
static int dd_job_exit_code(UV pid, DWORD *exit_code, DWORD *error_out) {
    int result = 0;
    AcquireSRWLockExclusive(&dd_job_lock);
    for (dd_job_entry *entry = dd_job_entries; entry != NULL; entry = entry->next) {
        if (entry->pid == pid) {
            DWORD wait_result = WaitForSingleObject(entry->process, 0);
            if (wait_result == WAIT_OBJECT_0) {
                if (GetExitCodeProcess(entry->process, exit_code)) result = 1;
                else {
                    *error_out = GetLastError();
                    result = -1;
                }
            }
            else if (wait_result == WAIT_FAILED) {
                *error_out = GetLastError();
                result = -1;
            }
            break;
        }
    }
    ReleaseSRWLockExclusive(&dd_job_lock);
    return result;
}
#endif

static char **dd_argv_from_av(pTHX_ AV *array, I32 *argc_out) {
    I32 last = av_len(array);
    if (last < 0) croak("GoRoutine spawn requires a non-empty argv array");
    if ((UV)last > (UV)(SIZE_MAX / sizeof(char *)) - 1)
        croak("GoRoutine argv array is too large");
    char **argv = (char **)calloc((size_t)last + 2, sizeof(char *));
    if (argv == NULL) croak("out of memory building GoRoutine argv");
    for (I32 index = 0; index <= last; ++index) {
        SV **slot = av_fetch(array, index, 0);
        if (slot == NULL || !SvOK(*slot) || SvROK(*slot)) {
            free(argv);
            croak("GoRoutine argv[%ld] must be a defined scalar", (long)index);
        }
        STRLEN len = 0;
        const char *text = SvPVbyte(*slot, len);
        if (memchr(text, '\0', len) != NULL) {
            free(argv);
            croak("GoRoutine argv[%ld] contains a NUL byte", (long)index);
        }
        argv[index] = (char *)text;
    }
    argv[last + 1] = NULL;
    *argc_out = last + 1;
    return argv;
}

#ifndef _WIN32
/* Frees a child environment built by dd_child_environment, including a
 * partially built one: the array is calloc-zeroed, so it is always
 * NULL-terminated at the first unfilled slot. It sits above the builder
 * because the builder frees its partial result before every croak. */
static void dd_child_environment_free(char **environment) {
    if (environment == NULL || environment == environ) return;
    for (size_t i = 0; environment[i] != NULL; ++i) free(environment[i]);
    free(environment);
}

static char **dd_child_environment(pTHX_ HV *options) {
    SV **slot = hv_fetch(options, "env", 3, 0);
    int clear_environment = dd_option_flag(aTHX_ options, "clear_env");
    char **result;
    size_t count = 0;
    size_t capacity;

    /* Perl's %ENV can be scrubbed to an empty environment in the
       WebSocket companion. Some libc/Perl combinations then expose
       a NULL environ pointer; preserve normal inheritance when it
       exists, and otherwise build the empty block below. */
    if (slot == NULL && !clear_environment && environ != NULL) return environ;
    if (slot != NULL && (!SvROK(*slot) || SvTYPE(SvRV(*slot)) != SVt_PVHV))
        croak("GoRoutine process option 'env' must be a hash reference");
    if (!clear_environment && environ != NULL)
        while (environ[count] != NULL) ++count;
    capacity = count + (slot != NULL ? (size_t)HvTOTALKEYS((HV *)SvRV(*slot)) : 0) + 1;
    result = (char **)calloc(capacity, sizeof(char *));
    if (result == NULL) croak("out of memory copying child environment");

    if (!clear_environment && environ != NULL) {
        for (size_t i = 0; i < count; ++i) {
            result[i] = strdup(environ[i]);
            if (result[i] == NULL) {
                dd_child_environment_free(result);
                croak("out of memory copying child environment");
            }
        }
    }

    if (slot == NULL) return result;

    HV *overrides = (HV *)SvRV(*slot);
    hv_iterinit(overrides);
    HE *entry;
    while ((entry = hv_iternext(overrides)) != NULL) {
        SV *key_sv = hv_iterkeysv(entry);
        SV *value_sv = hv_iterval(overrides, entry);
        STRLEN key_len = 0, value_len = 0;
        const char *key = SvPVbyte(key_sv, key_len);
        const char *value;
        if (key_len == 0 || memchr(key, '=', key_len) || memchr(key, '\0', key_len)) {
            dd_child_environment_free(result);
            croak("GoRoutine child environment keys must be non-empty and contain no '=' or NUL");
        }
        if (!SvOK(value_sv) || SvROK(value_sv)) {
            dd_child_environment_free(result);
            croak("GoRoutine child environment values must be defined scalars");
        }
        value = SvPVbyte(value_sv, value_len);
        if (memchr(value, '\0', value_len)) {
            dd_child_environment_free(result);
            croak("GoRoutine child environment values must not contain NUL");
        }

        char *assignment = (char *)malloc((size_t)key_len + (size_t)value_len + 2);
        if (assignment == NULL) {
            dd_child_environment_free(result);
            croak("out of memory preparing child environment override");
        }
        memcpy(assignment, key, key_len);
        assignment[key_len] = '=';
        memcpy(assignment + key_len + 1, value, value_len);
        assignment[key_len + value_len + 1] = '\0';

        size_t i;
        for (i = 0; i < count; ++i) {
            if (strncmp(result[i], key, key_len) == 0 && result[i][key_len] == '=') {
                free(result[i]);
                result[i] = assignment;
                break;
            }
        }
        if (i == count) result[count++] = assignment;
    }
    result[count] = NULL;
    return result;
}
#endif

#ifdef _WIN32
static char *dd_windows_command_line(pTHX_ char **argv, I32 argc) {
    size_t capacity = 1;
    for (I32 i = 0; i < argc; ++i) {
        size_t len = strlen(argv[i]);
        if (len > (SIZE_MAX - capacity - 4) / 2)
            croak("GoRoutine command line is too large");
        capacity += (len * 2) + 4;
    }
    char *line = (char *)malloc(capacity);
    if (line == NULL) croak("out of memory building GoRoutine command line");
    char *out = line;
    for (I32 i = 0; i < argc; ++i) {
        const char *arg = argv[i];
        int quote = *arg == '\0' || strpbrk(arg, " \t\n\v\"") != NULL;
        if (i) *out++ = ' ';
        if (quote) *out++ = '"';
        size_t slashes = 0;
        for (; *arg; ++arg) {
            if (*arg == '\\') {
                ++slashes;
                continue;
            }
            if (*arg == '"') {
                while (slashes--) { *out++ = '\\'; *out++ = '\\'; }
                *out++ = '\\';
                *out++ = '"';
                slashes = 0;
                continue;
            }
            while (slashes--) { *out++ = '\\'; }
            slashes = 0;
            *out++ = *arg;
        }
        if (quote) {
            while (slashes--) { *out++ = '\\'; *out++ = '\\'; }
            *out++ = '"';
        }
        else while (slashes--) { *out++ = '\\'; }
    }
    *out = '\0';
    return line;
}

static HANDLE dd_windows_redirect(const char *path, DWORD access) {
    if (path == NULL) return INVALID_HANDLE_VALUE;
    /* The redirect handle is handed to the child through STARTUPINFO, so
       it must be inheritable: CreateProcess with bInheritHandles only
       duplicates inheritable handles into the child. A NULL security
       attributes (the old code) creates a non-inheritable handle, so the
       child starts with no usable stdout/stderr and everything it prints
       vanishes, while the redirect files themselves are created empty. */
    SECURITY_ATTRIBUTES sa;
    sa.nLength = sizeof(sa);
    sa.lpSecurityDescriptor = NULL;
    sa.bInheritHandle = TRUE;
    return CreateFileA(path, access, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                       &sa, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
}

/* Close only the redirect handles this spawn actually opened. The
   stdin handle is the process standard handle when no stdin path was
   given and must not be closed, and a redirect handle is
   INVALID_HANDLE_VALUE when its path was not given or its open failed.
   Stdout and stderr redirected to the one path are the one handle
   (see dd_spawn_process), so the error end is closed only when it
   is a handle of its own: closing the shared handle twice could
   close whatever another routine was handed the value in between.
   The CreateProcessA failure block already closed all three; the
   earlier croak paths below must do the same, or the already-opened
   handles leak. (Q review 5979186129 on PR #82.) */
static void
dd_close_spawn_redirects(HANDLE child_in, HANDLE child_out, HANDLE child_err,
                         const char *stdin_path, const char *stdout_path, const char *stderr_path)
{
    if (stdin_path && child_in != INVALID_HANDLE_VALUE)
        CloseHandle(child_in);
    if (stdout_path && child_out != INVALID_HANDLE_VALUE)
        CloseHandle(child_out);
    if (stderr_path && child_err != INVALID_HANDLE_VALUE
        && child_err != child_out)
        CloseHandle(child_err);
}

/* Bounded handle inheritance (issue 593). CreateProcess with
   bInheritHandles TRUE and no handle list duplicates every
   inheritable handle in the parent into the child, not only the
   three standard handles named in STARTUPINFO, so a child that
   outlives its parent - a steward, a collector, a command
   producer - keeps the parent's stdout pipe open and the reader
   on the other end never sees end of file (builds 1089, 1093
   and 1094 printed complete TAP, then hung to the fail-safe).
   Every spawn therefore carries a STARTUPINFOEX whose
   PROC_THREAD_ATTRIBUTE_HANDLE_LIST (0x00020002) names exactly
   the de-duplicated standard handles placed in STARTUPINFO, and
   nothing else. There is no fallback: a list that cannot be
   built fails the spawn with the Windows error named, and no
   plain STARTUPINFO path survives. */

/* Whether a handle is a console end. GetConsoleMode answers
   only a console, but it asks GENERIC_READ: a console handle
   held with lesser access, a write-only CONOUT$ installed as
   a standard handle above all, refuses it with
   ERROR_ACCESS_DENIED, where NUL, a file and a pipe refuse
   with ERROR_INVALID_HANDLE. That refusal counts only on a
   character device, so the file type never judges alone -
   NUL is FILE_TYPE_CHAR too, and stays what it is. The error
   is read before GetFileType can set one of its own. */
static int dd_spawn_is_console(HANDLE handle) {
    DWORD console_mode = 0;
    DWORD error;
    if (GetConsoleMode(handle, &console_mode)) return 1;
    error = GetLastError();
    return error == ERROR_ACCESS_DENIED
        && GetFileType(handle) == FILE_TYPE_CHAR;
}

/* One standard handle made fit for the handle list, which may
   only contain inheritable handles. A handle already
   inheritable is used as it stands. A valid handle that is not
   inheritable is duplicated into an inheritable copy for this
   spawn only: the parent's own handle is never mutated with
   SetHandleInformation, because that is process-global state
   other routines are spawning from. A missing or unusable
   standard handle (no console, so GetStdHandle answers NULL or
   INVALID_HANDLE_VALUE, or the handle will not describe itself)
   opens NUL inheritable, when allow_nul says the handle came
   from the parent's own standard handles; a redirect or pipe
   this spawn opened itself failing to describe itself is a
   spawn failure instead, never silently replaced with NUL.
   A parent console handle takes NUL as well, explicitly
   (issue 593, Ryan's ruling): console handles are not ordinary
   file or pipe handles and CreateProcess can refuse one named
   in a handle list, and every child here is created with
   CREATE_NO_WINDOW, with no console of its own to use one
   through. GetConsoleMode is the test, never the file type
   alone: NUL and other devices are FILE_TYPE_CHAR just as a
   console is, and only a console answers GetConsoleMode.
   That call asks GENERIC_READ, so a write-only console end -
   CONOUT$ opened GENERIC_WRITE and installed as a standard
   handle - refuses it with ERROR_ACCESS_DENIED; that one
   refusal, on a character device, is a console too. NUL,
   files and pipes refuse with ERROR_INVALID_HANDLE, so they
   are never taken for one. Only a
   parent standard handle is judged this way - allow_nul is
   what says so - so a redirect or pipe this spawn opened is
   never filtered.
   A copy or NUL handle made here is returned in *owned so the
   caller closes it once the spawn attempt is over; *owned is
   NULL when the original handle is used. Returns the handle to
   place in STARTUPINFO, or NULL with *error set. */
static HANDLE dd_spawn_inheritable_handle(HANDLE original, DWORD access,
                                          int allow_nul, HANDLE *owned,
                                          DWORD *error) {
    DWORD flags = 0;
    *owned = NULL;
    if (original != NULL && original != INVALID_HANDLE_VALUE) {
        if (allow_nul && dd_spawn_is_console(original)) {
            /* A parent console end: NUL below, never the list. */
        }
        else if (GetHandleInformation(original, &flags)) {
            HANDLE copy = NULL;
            if (flags & HANDLE_FLAG_INHERIT) return original;
            if (!DuplicateHandle(GetCurrentProcess(), original,
                                 GetCurrentProcess(), &copy, 0, TRUE,
                                 DUPLICATE_SAME_ACCESS)) {
                *error = GetLastError();
                return NULL;
            }
            *owned = copy;
            return copy;
        }
        else if (!allow_nul) {
            *error = GetLastError();
            return NULL;
        }
    }
    else if (!allow_nul) {
        *error = ERROR_INVALID_HANDLE;
        return NULL;
    }
    {
        SECURITY_ATTRIBUTES sa;
        HANDLE nul;
        sa.nLength = sizeof(sa);
        sa.lpSecurityDescriptor = NULL;
        sa.bInheritHandle = TRUE;
        nul = CreateFileA("NUL", access,
                          FILE_SHARE_READ | FILE_SHARE_WRITE, &sa,
                          OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
        if (nul == INVALID_HANDLE_VALUE) {
            *error = GetLastError();
            return NULL;
        }
        *owned = nul;
        return nul;
    }
}

/* The attribute list carrying one handle list, or NULL with
   *error set. The sizing call is expected to fail with
   ERROR_INSUFFICIENT_BUFFER (122) and that one failure is
   success; any other sizing outcome, an allocation failure, or
   an initialise or update failure is the spawn's failure, with
   nothing left allocated. The handles array is the caller's and
   must stay alive until CreateProcess has returned. The caller
   releases a list it was given with DeleteProcThreadAttributeList
   and free, on the success and the failure path alike. */
static LPPROC_THREAD_ATTRIBUTE_LIST
dd_spawn_handle_attribute_list(HANDLE *handles, int count, DWORD *error) {
    SIZE_T size = 0;
    LPPROC_THREAD_ATTRIBUTE_LIST list;
    /* Captured in steps, never one compound condition: a sizing
       call that unexpectedly succeeds sets no last error, so
       reading one then would name whatever stale code an earlier
       call left behind. That outcome, and a 122 that sized
       nothing, name ERROR_INVALID_PARAMETER directly; a real
       failure names its own code, read before anything else can
       set one. */
    if (InitializeProcThreadAttributeList(NULL, 1, 0, &size)) {
        *error = ERROR_INVALID_PARAMETER;
        return NULL;
    }
    *error = GetLastError();
    if (*error != ERROR_INSUFFICIENT_BUFFER) {
        if (*error == ERROR_SUCCESS) *error = ERROR_INVALID_PARAMETER;
        return NULL;
    }
    if (size == 0) {
        *error = ERROR_INVALID_PARAMETER;
        return NULL;
    }
    list = (LPPROC_THREAD_ATTRIBUTE_LIST)malloc(size);
    if (list == NULL) {
        *error = ERROR_NOT_ENOUGH_MEMORY;
        return NULL;
    }
    if (!InitializeProcThreadAttributeList(list, 1, 0, &size)) {
        *error = GetLastError();
        free(list);
        return NULL;
    }
    if (!UpdateProcThreadAttribute(list, 0,
                                   PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
                                   handles,
                                   (SIZE_T)count * sizeof(HANDLE),
                                   NULL, NULL)) {
        *error = GetLastError();
        DeleteProcThreadAttributeList(list);
        free(list);
        return NULL;
    }
    return list;
}

/* The unguessable component of the stdin pipe's name: bytes from
   the platform's cryptographic generator, BCryptGenRandom, loaded
   on first use the way this project loads its crypto library
   elsewhere, so the build gains no new link dependency. A pipe
   name no local process can predict cannot be pre-created to
   block a spawn. Returns 1 when the buffer was filled, else 0. */
typedef long (WINAPI *dd_bcrypt_gen_random_fn)(void *, unsigned char *,
                                               unsigned long, unsigned long);
/* Both lazy-load statics are published and read through the
   Interlocked operations, which carry full barriers: volatile
   alone orders only the compiler, and on a weakly ordered target
   the tried flag could be observed before the pointer store is
   visible. The library handle is held in a static alongside the
   function pointer, so the loaded library stays accounted for;
   on the path where the symbol lookup fails the library is freed
   again at once. */
static volatile dd_bcrypt_gen_random_fn dd_bcrypt_gen_random = NULL;
static volatile LONG dd_bcrypt_gen_random_tried = 0;
static HMODULE dd_bcrypt_module = NULL;
/* The load is guarded by a lock of its own, never the stdin
   registry lock: it happens once, on the first spawn that needs
   a pipe name, and holding the registry-wide lock across it
   would couple that one-time delay into every concurrent write
   and close on the registry. */
static SRWLOCK dd_bcrypt_lock = SRWLOCK_INIT;

static int dd_pipe_name_random(unsigned char *buffer, unsigned long length) {
    dd_bcrypt_gen_random_fn generate;
    if (InterlockedCompareExchange(&dd_bcrypt_gen_random_tried, 0, 0) == 0) {
        /* The lazy load is guarded by its own lock, double-checked:
           the flag is published last, through InterlockedExchange,
           only after the pointer is published the same way, so a
           concurrent first use on any target observes either the
           unloaded state or the fully published pair, never a
           flag set with the pointer not yet visible. */
        AcquireSRWLockExclusive(&dd_bcrypt_lock);
        if (InterlockedCompareExchange(&dd_bcrypt_gen_random_tried, 0, 0) == 0) {
            HMODULE bcrypt = LoadLibraryA("bcrypt.dll");
            if (bcrypt) {
                dd_bcrypt_gen_random_fn loaded = (dd_bcrypt_gen_random_fn)
                    GetProcAddress(bcrypt, "BCryptGenRandom");
                if (loaded) {
                    dd_bcrypt_module = bcrypt;
                    InterlockedExchangePointer(
                        (PVOID volatile *)&dd_bcrypt_gen_random, (PVOID)loaded);
                }
                else {
                    FreeLibrary(bcrypt);
                }
            }
            InterlockedExchange(&dd_bcrypt_gen_random_tried, 1);
        }
        ReleaseSRWLockExclusive(&dd_bcrypt_lock);
    }
    generate = (dd_bcrypt_gen_random_fn)InterlockedCompareExchangePointer(
        (PVOID volatile *)&dd_bcrypt_gen_random, NULL, NULL);
    if (!generate) return 0;
    /* 0x02 is BCRYPT_USE_SYSTEM_PREFERRED_RNG, valid with a NULL
       algorithm handle; the call returns an NTSTATUS, 0 on success. */
    return generate(NULL, buffer, length, 0x02) == 0;
}

static UV dd_spawn_process(pTHX_ AV *argv_array, HV *options) {
    I32 argc = 0;
    char **argv = dd_argv_from_av(aTHX_ argv_array, &argc);
    char *line = dd_windows_command_line(aTHX_ argv, argc);
    const char *cwd = dd_option_text(aTHX_ options, "cwd");
    const char *stdout_path = dd_option_text(aTHX_ options, "stdout");
    const char *stderr_path = dd_option_text(aTHX_ options, "stderr");
    const char *stdin_path = dd_option_text(aTHX_ options, "stdin");
    int stdin_pipe = dd_option_flag(aTHX_ options, "stdin_pipe");
    int job_object = dd_option_flag(aTHX_ options, "job_object");
    HANDLE job = NULL;
    STARTUPINFOEXA startup;
    PROCESS_INFORMATION process;
    /* As with the stdout/stderr redirects below, the stdin file handle
       must be inheritable or the child cannot read it. */
    SECURITY_ATTRIBUTES inherit_sa;
    inherit_sa.nLength = sizeof(inherit_sa);
    inherit_sa.lpSecurityDescriptor = NULL;
    inherit_sa.bInheritHandle = TRUE;
    /* The stdin_pipe shape (issue 272 part 1): the child's stdin
       is a pipe created here; the read end goes to the child and
       the write end, made non-inheritable so no other child can
       inherit it, is registered against the pid at the end of a
       successful spawn for write_stdin and close_stdin. */
    HANDLE pipe_read = NULL;
    HANDLE pipe_write = NULL;
    if (stdin_pipe) {
        /* The write end must be overlapped from birth: an
           anonymous pipe's handle cannot be reopened for
           overlapped use - the endpoint admits one open at a
           time and answers a reopen busy - so the pipe is a
           named pipe created in the shape write_stdin needs,
           under a name unique to this spawn and unguessable: the
           process id, a process-wide counter and the tick count
           make it unique, and sixteen bytes from the platform's
           cryptographic generator, hex encoded, make it
           unpredictable, so no local process can pre-create the
           name to block the spawn. The write end is created
           non-inheritable, so no other child can inherit it; the
           read end is opened inheritable and goes to the child
           as its stdin, as the anonymous pipe's read end did. */
        static volatile LONG dd_pipe_counter = 0;
        char pipe_name[160];
        char random_hex[33];
        unsigned char random_bytes[16];
        SECURITY_ATTRIBUTES write_sa;
        LONG sequence = InterlockedIncrement(&dd_pipe_counter);
        int index;
        if (!dd_pipe_name_random(random_bytes, sizeof(random_bytes))) {
            free(line); free(argv);
            croak("unable to draw randomness for the GoRoutine child stdin pipe name");
        }
        for (index = 0; index < 16; index++)
            snprintf(random_hex + index * 2, 3, "%02x", random_bytes[index]);
        random_hex[32] = '\0';
        /* The formatted name is checked, not assumed: on truncation
           the spawn fails closed rather than continuing with a
           shortened name whose unguessable component is cut down. */
        if (snprintf(pipe_name, sizeof(pipe_name),
                "\\\\.\\pipe\\d2-goroutine-stdin-%lu-%ld-%llu-%s",
                (unsigned long)GetCurrentProcessId(), (long)sequence,
                (unsigned long long)GetTickCount64(), random_hex)
            >= (int)sizeof(pipe_name)) {
            free(line); free(argv);
            croak("unable to format the GoRoutine child stdin pipe name");
        }
        write_sa.nLength = sizeof(write_sa);
        write_sa.lpSecurityDescriptor = NULL;
        write_sa.bInheritHandle = FALSE;
        /* The buffer is sized to the capacity the POSIX side
           presents by default (65536 bytes): a write larger than
           the buffer cannot complete while the child is not
           reading, so at the anonymous pipe's 4096 default an
           8192-byte write into an empty pipe came back as
           would-block with nothing accepted, where POSIX accepts
           it whole. At this size a write the pipe can hold is
           accepted whole, and would-block is reported only once
           the pipe is genuinely full. */
        pipe_write = CreateNamedPipeA(pipe_name,
            PIPE_ACCESS_OUTBOUND | FILE_FLAG_OVERLAPPED,
            PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT,
            1, 65536, 65536, 0, &write_sa);
        if (pipe_write == INVALID_HANDLE_VALUE) {
            DWORD error = GetLastError();
            free(line); free(argv);
            croak("unable to create GoRoutine child stdin pipe (Windows error %lu)", (unsigned long)error);
        }
        pipe_read = CreateFileA(pipe_name, GENERIC_READ,
            FILE_SHARE_READ | FILE_SHARE_WRITE, &inherit_sa,
            OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
        if (pipe_read == INVALID_HANDLE_VALUE) {
            DWORD error = GetLastError();
            CloseHandle(pipe_write);
            free(line); free(argv);
            croak("unable to open GoRoutine child stdin pipe read end (Windows error %lu)", (unsigned long)error);
        }
        /* The read end is already open, so the connect completes
           at once; ERROR_PIPE_CONNECTED is the success shape for
           a client that arrived before the connect call. */
        if (!ConnectNamedPipe(pipe_write, NULL)) {
            /* The error is captured once, on the call's return: a
               second GetLastError read for the croak could report
               a stale code. ERROR_PIPE_CONNECTED is success here. */
            DWORD error = GetLastError();
            if (error != ERROR_PIPE_CONNECTED) {
                CloseHandle(pipe_read); CloseHandle(pipe_write);
                free(line); free(argv);
                croak("unable to connect GoRoutine child stdin pipe (Windows error %lu)", (unsigned long)error);
            }
        }
    }
    HANDLE child_in = stdin_pipe ? pipe_read
        : stdin_path ? CreateFileA(stdin_path, GENERIC_READ,
        FILE_SHARE_READ | FILE_SHARE_WRITE, &inherit_sa, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL)
        : GetStdHandle(STD_INPUT_HANDLE);
    /* Stdout and stderr redirected to the one path are the one
       handle, opened once (issue 593, build 1126). Two opens of
       the one file carry two file pointers, each seeked to the
       end below, so the child's streams write over each other
       at the same offsets - the unbuffered error line first,
       then the buffered output flushed over it at exit - and
       only the last writer survives. The one handle is the
       shape a shell's 2>&1 gives a child: one file pointer, so
       the streams follow each other, and the handle list's
       de-duplication then names a genuinely shared handle.
       POSIX needs no such care, because its redirects open with
       O_APPEND and every write lands at the end whatever the
       offsets say. The paths are compared as given; two
       spellings of one file are still two opens, as they were. */
    int same_redirect = stdout_path && stderr_path
        && strcmp(stdout_path, stderr_path) == 0;
    HANDLE child_out = dd_windows_redirect(stdout_path, GENERIC_WRITE);
    HANDLE child_err = same_redirect ? child_out
        : dd_windows_redirect(stderr_path, GENERIC_WRITE);
    if (stdin_path && child_in == INVALID_HANDLE_VALUE) {
        DWORD error = GetLastError();
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path, stdout_path, stderr_path);
        free(line); free(argv);
        croak("unable to open GoRoutine child stdin (Windows error %lu)", (unsigned long)error);
    }
    if (stdout_path && child_out == INVALID_HANDLE_VALUE) {
        DWORD error = GetLastError();
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path, stdout_path, stderr_path);
        if (stdin_pipe) { CloseHandle(pipe_read); CloseHandle(pipe_write); }
        free(line); free(argv);
        croak("unable to open GoRoutine child stdout (Windows error %lu)", (unsigned long)error);
    }
    if (stderr_path && child_err == INVALID_HANDLE_VALUE) {
        DWORD error = GetLastError();
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path, stdout_path, stderr_path);
        if (stdin_pipe) { CloseHandle(pipe_read); CloseHandle(pipe_write); }
        free(line); free(argv);
        croak("unable to open GoRoutine child stderr (Windows error %lu)", (unsigned long)error);
    }
    if (stdout_path && SetFilePointer(child_out, 0, NULL, FILE_END) == INVALID_SET_FILE_POINTER
        && GetLastError() != NO_ERROR) {
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path, stdout_path, stderr_path);
        if (stdin_pipe) { CloseHandle(pipe_read); CloseHandle(pipe_write); }
        free(line); free(argv);
        croak("unable to seek GoRoutine child stdout");
    }
    if (stderr_path && !same_redirect
        && SetFilePointer(child_err, 0, NULL, FILE_END) == INVALID_SET_FILE_POINTER
        && GetLastError() != NO_ERROR) {
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path, stdout_path, stderr_path);
        if (stdin_pipe) { CloseHandle(pipe_read); CloseHandle(pipe_write); }
        free(line); free(argv);
        croak("unable to seek GoRoutine child stderr");
    }
    /* The bounded handle list (issue 593): exactly the standard
       handles placed in STARTUPINFO below, de-duplicated by
       handle value, because the list rejects a value named
       twice - unredirected stdout and stderr can be the one
       handle. A redirect or the stdin pipe is this spawn's own
       handle and must describe itself; an unredirected standard
       handle may be missing or unusable with no console, and
       takes NUL or an inheritable copy instead. Any failure
       here fails the spawn before a child exists, with the
       Windows error named and every handle this spawn opened
       closed; there is no inherit-everything path. */
    HANDLE std_handles[3] = { NULL, NULL, NULL };
    HANDLE owned_handles[3] = { NULL, NULL, NULL };
    HANDLE listed_handles[3];
    int listed_count = 0;
    DWORD list_error = ERROR_SUCCESS;
    LPPROC_THREAD_ATTRIBUTE_LIST attributes = NULL;
    std_handles[0] = dd_spawn_inheritable_handle(
        child_in, GENERIC_READ, !(stdin_path || stdin_pipe),
        &owned_handles[0], &list_error);
    if (std_handles[0] != NULL)
        std_handles[1] = dd_spawn_inheritable_handle(
            stdout_path ? child_out : GetStdHandle(STD_OUTPUT_HANDLE),
            GENERIC_WRITE, !stdout_path, &owned_handles[1], &list_error);
    if (std_handles[0] != NULL && std_handles[1] != NULL)
        std_handles[2] = dd_spawn_inheritable_handle(
            stderr_path ? child_err : GetStdHandle(STD_ERROR_HANDLE),
            GENERIC_WRITE, !stderr_path, &owned_handles[2], &list_error);
    if (std_handles[0] != NULL && std_handles[1] != NULL
        && std_handles[2] != NULL) {
        int i, j;
        for (i = 0; i < 3; i++) {
            int seen = 0;
            for (j = 0; j < listed_count; j++)
                if (listed_handles[j] == std_handles[i]) seen = 1;
            if (!seen) listed_handles[listed_count++] = std_handles[i];
        }
        attributes = dd_spawn_handle_attribute_list(listed_handles,
                                                    listed_count,
                                                    &list_error);
    }
    if (attributes == NULL) {
        int i;
        for (i = 0; i < 3; i++)
            if (owned_handles[i] != NULL) CloseHandle(owned_handles[i]);
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path, stdout_path, stderr_path);
        if (stdin_pipe) { CloseHandle(pipe_read); CloseHandle(pipe_write); }
        free(line); free(argv);
        croak("unable to bound GoRoutine child handle inheritance (Windows error %lu)", (unsigned long)list_error);
    }
    ZeroMemory(&startup, sizeof(startup));
    ZeroMemory(&process, sizeof(process));
    startup.StartupInfo.cb = sizeof(startup);
    startup.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
    startup.StartupInfo.hStdInput = std_handles[0];
    startup.StartupInfo.hStdOutput = std_handles[1];
    startup.StartupInfo.hStdError = std_handles[2];
    startup.lpAttributeList = attributes;
    {
        /* EXTENDED_STARTUPINFO_PRESENT (0x00080000) beside the
           standing flags, so CREATE_NO_WINDOW and the job
           object's CREATE_SUSPENDED discipline are unchanged.
           The attribute list and any copy or NUL handle made for
           this spawn are released as soon as the attempt returns,
           success or failure: a created child holds its own
           duplicates by then. */
        BOOL created = CreateProcessA(
            NULL, line, NULL, NULL, TRUE,
            CREATE_NO_WINDOW | EXTENDED_STARTUPINFO_PRESENT
                | (job_object ? CREATE_SUSPENDED : 0),
            NULL, cwd, &startup.StartupInfo, &process);
        DWORD error = created ? ERROR_SUCCESS : GetLastError();
        int i;
        DeleteProcThreadAttributeList(attributes);
        free(attributes);
        for (i = 0; i < 3; i++)
            if (owned_handles[i] != NULL) CloseHandle(owned_handles[i]);
        if (!created) {
            dd_close_spawn_redirects(child_in, child_out, child_err,
                stdin_path, stdout_path, stderr_path);
            if (stdin_pipe) { CloseHandle(pipe_read); CloseHandle(pipe_write); }
            free(line); free(argv);
            croak("unable to create GoRoutine child process (Windows error %lu)", (unsigned long)error);
        }
    }
    if (job_object) {
        /* The Job Object (issue 313 D2): the process was created
           suspended, and the job is created and assigned before
           the process runs free, so every process it ever spawns
           is a member from birth and termination over the job
           reaches the whole tree, group escapees included.
           KILL_ON_JOB_CLOSE makes the registry's eventual close
           of the job handle the final backstop for any member
           still standing. Any failure here ends the suspended
           process rather than letting it run unassigned. */
        job = CreateJobObjectA(NULL, NULL);
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits;
        ZeroMemory(&limits, sizeof(limits));
        limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        if (job == NULL
            || !SetInformationJobObject(job, JobObjectExtendedLimitInformation,
                                        &limits, sizeof(limits))
            || !AssignProcessToJobObject(job, process.hProcess)) {
            DWORD error = GetLastError();
            if (job != NULL) CloseHandle(job);
            TerminateProcess(process.hProcess, 127);
            CloseHandle(process.hThread);
            CloseHandle(process.hProcess);
            dd_close_spawn_redirects(child_in, child_out, child_err,
                stdin_path, stdout_path, stderr_path);
            if (stdin_pipe) { CloseHandle(pipe_read); CloseHandle(pipe_write); }
            free(line); free(argv);
            croak("unable to assign GoRoutine child process to its job object (Windows error %lu)", (unsigned long)error);
        }
    }
    if (!dd_job_register((UV)process.dwProcessId, job_object ? job : NULL,
                         process.hProcess)) {
        if (job != NULL) CloseHandle(job);
        TerminateProcess(process.hProcess, 127);
        CloseHandle(process.hThread);
        CloseHandle(process.hProcess);
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path, stdout_path, stderr_path);
        if (stdin_pipe) { CloseHandle(pipe_read); CloseHandle(pipe_write); }
        free(line); free(argv);
        croak("unable to register GoRoutine child process");
    }
    if (job_object) ResumeThread(process.hThread);
    CloseHandle(process.hThread);
    if (stdin_path || stdin_pipe) CloseHandle(child_in);
    if (stdout_path) CloseHandle(child_out);
    if (stderr_path && !same_redirect) CloseHandle(child_err);
    if (stdin_pipe) dd_stdin_register((UV)process.dwProcessId, pipe_write);
    free(line); free(argv);
    return (UV)process.dwProcessId;
}
#else

static UV dd_spawn_process(pTHX_ AV *argv_array, HV *options) {
    I32 argc = 0;
    char **argv = dd_argv_from_av(aTHX_ argv_array, &argc);
    const char *cwd = dd_option_text(aTHX_ options, "cwd");
    const char *stdout_path = dd_option_text(aTHX_ options, "stdout");
    const char *stderr_path = dd_option_text(aTHX_ options, "stderr");
    const char *stdin_path = dd_option_text(aTHX_ options, "stdin");
    int stdin_pipe = dd_option_flag(aTHX_ options, "stdin_pipe");
    char **child_env = dd_child_environment(aTHX_ options);
    posix_spawn_file_actions_t actions;
    posix_spawnattr_t attributes;
    posix_spawnattr_t *attributes_ptr = NULL;
    int attributes_initialized = 0;
    int process_group = 0;
    SV **group_slot = hv_fetch(options, "process_group", 13, 0);
    if (group_slot != NULL && SvOK(*group_slot)) process_group = SvTRUE(*group_slot) ? 1 : 0;
    /* The stdin_pipe shape (issue 272 part 1): the child's stdin
       is a pipe created here; the read end is duplicated onto the
       child's stdin by the file actions, and the write end -
       nonblocking, so a caller never waits on a full pipe, and
       close-on-exec, so no other child inherits it - is
       registered against the pid after a successful spawn for
       write_stdin and close_stdin. */
    int pipe_fds[2] = { -1, -1 };
    if (stdin_pipe) {
        if (pipe(pipe_fds) != 0) {
            int error = errno;
            dd_child_environment_free(child_env); free(argv);
            croak("unable to create GoRoutine child stdin pipe: %s", strerror(error));
        }
        /* Both ends must sit above descriptor 2 before the file
           actions are built: a parent whose own standard
           descriptors are closed can be handed 0, 1 or 2 by
           pipe(), and an end sitting on a standard descriptor
           would be closed by the actions' own addclose steps
           after the dup onto the child's stdin. */
        for (int i = 0; i < 2; i++) {
            if (pipe_fds[i] < 3) {
                int raised = fcntl(pipe_fds[i], F_DUPFD, 3);
                if (raised < 0) {
                    int error = errno;
                    close(pipe_fds[0]); close(pipe_fds[1]);
                    dd_child_environment_free(child_env); free(argv);
                    croak("unable to raise GoRoutine child stdin pipe descriptor: %s", strerror(error));
                }
                close(pipe_fds[i]);
                pipe_fds[i] = raised;
            }
        }
        if (fcntl(pipe_fds[0], F_SETFD, FD_CLOEXEC) < 0
            || fcntl(pipe_fds[1], F_SETFD, FD_CLOEXEC) < 0) {
            int error = errno;
            close(pipe_fds[0]); close(pipe_fds[1]);
            dd_child_environment_free(child_env); free(argv);
            croak("unable to set GoRoutine child stdin pipe close-on-exec: %s", strerror(error));
        }
        int flags = fcntl(pipe_fds[1], F_GETFL, 0);
        if (flags < 0 || fcntl(pipe_fds[1], F_SETFL, flags | O_NONBLOCK) < 0) {
            int error = errno;
            close(pipe_fds[0]); close(pipe_fds[1]);
            dd_child_environment_free(child_env); free(argv);
            croak("unable to set GoRoutine child stdin pipe non-blocking: %s", strerror(error));
        }
    }
    int rc = posix_spawn_file_actions_init(&actions);
    if (rc != 0) { if (pipe_fds[0] >= 0) { close(pipe_fds[0]); close(pipe_fds[1]); } dd_child_environment_free(child_env); free(argv); croak("unable to initialise GoRoutine process actions: %s", strerror(rc)); }
    if (stdin_path) rc = posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, stdin_path, O_RDONLY, 0);
    if (rc == 0 && stdin_pipe) {
        rc = posix_spawn_file_actions_adddup2(&actions, pipe_fds[0], STDIN_FILENO);
        if (rc == 0) rc = posix_spawn_file_actions_addclose(&actions, pipe_fds[0]);
        if (rc == 0) rc = posix_spawn_file_actions_addclose(&actions, pipe_fds[1]);
    }
    if (rc == 0 && stdout_path) rc = posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, stdout_path, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (rc == 0 && stderr_path) rc = posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, stderr_path, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (rc != 0) {
        if (pipe_fds[0] >= 0) { close(pipe_fds[0]); close(pipe_fds[1]); }
            posix_spawn_file_actions_destroy(&actions); dd_child_environment_free(child_env); free(argv);
        croak("unable to configure GoRoutine child file actions: %s", strerror(rc));
    }
    if (process_group) {
        short flags = POSIX_SPAWN_SETPGROUP;
        rc = posix_spawnattr_init(&attributes);
        if (rc == 0) attributes_initialized = 1;
        if (rc == 0) rc = posix_spawnattr_setflags(&attributes, flags);
        if (rc == 0) rc = posix_spawnattr_setpgroup(&attributes, 0);
        if (rc != 0) {
            if (attributes_initialized) posix_spawnattr_destroy(&attributes);
            if (pipe_fds[0] >= 0) { close(pipe_fds[0]); close(pipe_fds[1]); }
            posix_spawn_file_actions_destroy(&actions); dd_child_environment_free(child_env); free(argv);
            croak("unable to configure GoRoutine child process group: %s", strerror(rc));
        }
        attributes_ptr = &attributes;
    }
    char **child_argv = argv;
    char **wrapped_argv = NULL;
    if (cwd && *cwd) {
#if defined(__GLIBC__) || defined(__APPLE__)
        rc = posix_spawn_file_actions_addchdir_np(&actions, cwd);
        if (rc != 0) {
            if (pipe_fds[0] >= 0) { close(pipe_fds[0]); close(pipe_fds[1]); }
            posix_spawn_file_actions_destroy(&actions); dd_child_environment_free(child_env); free(argv);
            croak("unable to set GoRoutine child working directory: %s", strerror(rc));
        }
#else
        static char chdir_script[] = "cd \"$1\" || exit; shift; exec \"$@\"";
        wrapped_argv = (char **)calloc((size_t)argc + 5, sizeof(char *));
        if (wrapped_argv == NULL) {
            if (pipe_fds[0] >= 0) { close(pipe_fds[0]); close(pipe_fds[1]); }
            posix_spawn_file_actions_destroy(&actions); dd_child_environment_free(child_env); free(argv);
            croak("out of memory preparing GoRoutine child working directory");
        }
        wrapped_argv[0] = (char *)"/bin/sh";
        wrapped_argv[1] = (char *)"-c";
        wrapped_argv[2] = chdir_script;
        wrapped_argv[3] = (char *)"goroutine-spawn";
        wrapped_argv[4] = (char *)cwd;
        for (I32 i = 0; i < argc; ++i) wrapped_argv[i + 5] = argv[i];
        child_argv = wrapped_argv;
#endif
    }
    pid_t pid = 0;
    rc = posix_spawnp(&pid, child_argv[0], &actions, attributes_ptr, child_argv, child_env);
    if (attributes_ptr != NULL) posix_spawnattr_destroy(attributes_ptr);
    posix_spawn_file_actions_destroy(&actions);
    free(wrapped_argv);
    free(argv);
    dd_child_environment_free(child_env);
    if (pipe_fds[0] >= 0) {
        close(pipe_fds[0]);
        if (rc == 0) dd_stdin_register((UV)pid, pipe_fds[1]);
        else close(pipe_fds[1]);
    }
    if (rc != 0) croak("unable to spawn GoRoutine child process: %s", strerror(rc));
    return (UV)pid;
}
#endif

/* The native termination primitives (issue 325 Stage 2): the
   process-table read and parse, the descendants walk and the
   validate-and-signal step, moved from Perl into this layer as
   data-returning entry points, on the Stage 1 investigation's
   recommendation. One parser per platform: Linux reads /proc,
   macOS reads the kernel's process list through sysctl (whose
   start time is exact, where the ps lstart string the Perl
   layer used carries one-second granularity), and Windows
   reads no table at all - its command producers terminate over
   their Job Object, so the table there is absent, as it is on
   every platform with no table reader: absence means the
   platform offers no table to read. The escalation sequence and every policy stay in Perl;
   these primitives hold no policy. */

typedef struct dd_proc_row {
    UV pid;
    UV ppid;
    char state;
    char token[64];
} dd_proc_row;

#if defined(__linux__)

/* One process's row from /proc/<pid>/stat: state, parent pid
   and the start-time token (field 22, counted from the
   process's birth, in clock ticks since boot). The field list
   starts after the LAST closing parenthesis on the line: the
   command name in parentheses can itself contain spaces and
   parentheses, and no field after it contains a parenthesis,
   so the last one is always the name's own closing
   parenthesis. Returns 0 when the process is not there to
   read. */
static int dd_proc_read_row(UV pid, dd_proc_row *row) {
    char path[48];
    char buf[8192];
    FILE *fh;
    char *close_paren;
    char *cursor;
    char *fields[24];
    int nfields = 0;
    snprintf(path, sizeof(path), "/proc/%" UVuf "/stat", pid);
    fh = fopen(path, "r");
    if (fh == NULL) return 0;
    if (fgets(buf, sizeof(buf), fh) == NULL) { fclose(fh); return 0; }
    fclose(fh);
    close_paren = strrchr(buf, ')');
    if (close_paren == NULL) return 0;
    cursor = close_paren + 1;
    while (*cursor != '\0' && nfields < 24) {
        while (*cursor == ' ') cursor++;
        if (*cursor == '\0' || *cursor == '\n') break;
        fields[nfields++] = cursor;
        while (*cursor != '\0' && *cursor != ' ' && *cursor != '\n') cursor++;
        if (*cursor != '\0') { *cursor = '\0'; cursor++; }
    }
    if (nfields < 20) return 0;
    row->pid = pid;
    row->state = fields[0][0];
    row->ppid = (UV)strtoul(fields[1], NULL, 10);
    snprintf(row->token, sizeof(row->token), "%s", fields[19]);
    return 1;
}

/* The whole table. Returns 0 when /proc cannot be opened -
   the table is absent - and 1 otherwise, with the rows in a
   malloc'd array the caller frees. */
static int dd_proc_collect(dd_proc_row **rows_out, size_t *count_out) {
    DIR *dir = opendir("/proc");
    size_t cap = 256;
    size_t count = 0;
    dd_proc_row *rows;
    struct dirent *entry;
    if (dir == NULL) return 0;
    rows = (dd_proc_row *)malloc(cap * sizeof(dd_proc_row));
    if (rows == NULL) { closedir(dir); croak("out of memory reading the process table"); }
    while ((entry = readdir(dir)) != NULL) {
        const char *name = entry->d_name;
        const char *p;
        UV pid = 0;
        int numeric = *name != '\0';
        for (p = name; *p != '\0'; p++) {
            if (*p < '0' || *p > '9') { numeric = 0; break; }
            pid = pid * 10 + (UV)(*p - '0');
        }
        if (!numeric) continue;
        if (count == cap) {
            dd_proc_row *grown;
            cap *= 2;
            grown = (dd_proc_row *)realloc(rows, cap * sizeof(dd_proc_row));
            if (grown == NULL) { free(rows); closedir(dir); croak("out of memory reading the process table"); }
            rows = grown;
        }
        if (dd_proc_read_row(pid, &rows[count])) count++;
    }
    closedir(dir);
    *rows_out = rows;
    *count_out = count;
    return 1;
}

#  ifndef SYS_pidfd_open
#    define SYS_pidfd_open 434
#  endif
#  ifndef SYS_pidfd_send_signal
#    define SYS_pidfd_send_signal 424
#  endif

/* Whether this kernel offers pidfd, probed once on the
   calling process itself: pidfd_open exists from Linux 5.1.
   The probe answers "usable here", so a sandbox that refuses
   the syscall reports not offered rather than offered and
   failing at signal time. The probe and its cached answer
   stand under a dedicated lock (Q's finding on PR 338): the
   engine calls these seams from more than one thread, and
   two racing first calls - one meeting a transient failure
   such as fd exhaustion - could otherwise cache a wrong
   answer for the process's life. The lock is taken on every
   call; uncontended, it costs nothing beside the syscalls
   the callers go on to make. */
static pthread_mutex_t dd_pidfd_lock = PTHREAD_MUTEX_INITIALIZER;
static int dd_pidfd_offered_cache = -1;

static int dd_pidfd_offered(void) {
    int offered;
    pthread_mutex_lock(&dd_pidfd_lock);
    if (dd_pidfd_offered_cache < 0) {
        long fd = syscall(SYS_pidfd_open, (pid_t)getpid(), 0);
        if (fd >= 0) { close((int)fd); dd_pidfd_offered_cache = 1; }
        else dd_pidfd_offered_cache = 0;
    }
    offered = dd_pidfd_offered_cache;
    pthread_mutex_unlock(&dd_pidfd_lock);
    return offered;
}

#elif defined(__APPLE__)

#  include <sys/sysctl.h>
#  include <sys/user.h>

static void dd_proc_row_from_kinfo(const struct kinfo_proc *kp, dd_proc_row *row) {
    row->pid = (UV)kp->kp_proc.p_pid;
    row->ppid = (UV)kp->kp_eproc.e_ppid;
    switch (kp->kp_proc.p_stat) {
        case SZOMB: row->state = 'Z'; break;
        case SRUN:  row->state = 'R'; break;
        case SSTOP: row->state = 'T'; break;
        default:    row->state = 'S'; break;
    }
    /* The exact start time, seconds and microseconds: two
       processes born inside one second carry different
       tokens, which the ps lstart string could not say. */
    snprintf(row->token, sizeof(row->token), "%ld.%06d",
             (long)kp->kp_proc.p_starttime.tv_sec,
             (int)kp->kp_proc.p_starttime.tv_usec);
}

static int dd_proc_read_row(UV pid, dd_proc_row *row) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, (int)pid };
    struct kinfo_proc kp;
    size_t len = sizeof(kp);
    if (sysctl(mib, 4, &kp, &len, NULL, 0) != 0) return 0;
    if (len == 0 || kp.kp_proc.p_pid != (pid_t)pid) return 0;
    dd_proc_row_from_kinfo(&kp, row);
    return 1;
}

static int dd_proc_collect(dd_proc_row **rows_out, size_t *count_out) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t len = 0;
    size_t count;
    size_t i;
    struct kinfo_proc *procs;
    dd_proc_row *rows;
    if (sysctl(mib, 4, NULL, &len, NULL, 0) != 0) return 0;
    procs = (struct kinfo_proc *)malloc(len ? len : sizeof(struct kinfo_proc));
    if (procs == NULL) croak("out of memory reading the process table");
    if (sysctl(mib, 4, procs, &len, NULL, 0) != 0) { free(procs); return 0; }
    count = len / sizeof(struct kinfo_proc);
    rows = (dd_proc_row *)malloc((count ? count : 1) * sizeof(dd_proc_row));
    if (rows == NULL) { free(procs); croak("out of memory reading the process table"); }
    for (i = 0; i < count; i++) dd_proc_row_from_kinfo(&procs[i], &rows[i]);
    free(procs);
    *rows_out = rows;
    *count_out = count;
    return 1;
}

#endif

/* process_table(): { rows => [{pid, ppid, state,
   start_token}], table_absent => 0|1 } */
static SV *dd_proc_table_sv(pTHX) {
    HV *table = newHV();
    AV *rows_av = newAV();
    int absent = 1;
#if defined(__linux__) || defined(__APPLE__)
    dd_proc_row *rows = NULL;
    size_t count = 0;
    size_t i;
    if (dd_proc_collect(&rows, &count)) {
        absent = 0;
        for (i = 0; i < count; i++) {
            HV *row = newHV();
            char state[2];
            state[0] = rows[i].state;
            state[1] = '\0';
            hv_store(row, "pid", 3, newSVuv(rows[i].pid), 0);
            hv_store(row, "ppid", 4, newSVuv(rows[i].ppid), 0);
            hv_store(row, "state", 5, newSVpv(state, 1), 0);
            hv_store(row, "start_token", 11, newSVpv(rows[i].token, 0), 0);
            av_push(rows_av, newRV_noinc((SV *)row));
        }
        free(rows);
    }
#else
    /* No table reader on this platform: the table stays absent,
       with no rows collected. */
#endif
    hv_store(table, "rows", 4, newRV_noinc((SV *)rows_av), 0);
    hv_store(table, "table_absent", 12, newSViv(absent), 0);
    return newRV_noinc((SV *)table);
}

/* process_row($pid): one process's row - {pid, ppid, state,
   start_token} - from the per-pid native read, or undef when
   the process is not there to read or the platform offers no
   table reader. The token is the table's own token for the
   process: on macOS the sysctl start time at microsecond
   granularity, on Linux the procfs start ticks, so a caller
   the whole table cannot serve still judges identity in the
   one token space the platform has. */
static SV *dd_proc_row_sv(pTHX_ UV pid) {
#if defined(__linux__) || defined(__APPLE__)
    dd_proc_row row;
    HV *hash;
    char state[2];
    if (!dd_proc_read_row(pid, &row)) return newSV(0);
    hash = newHV();
    state[0] = row.state;
    state[1] = '\0';
    hv_store(hash, "pid", 3, newSVuv(row.pid), 0);
    hv_store(hash, "ppid", 4, newSVuv(row.ppid), 0);
    hv_store(hash, "state", 5, newSVpv(state, 1), 0);
    hv_store(hash, "start_token", 11, newSVpv(row.token, 0), 0);
    return newRV_noinc((SV *)hash);
#else
    (void)pid;
    return newSV(0);
#endif
}

/* descendants_of($rows, $root): the descendant pids of the
   root in a supplied table, as an array reference. The root
   itself is never in the set, a root with no row of its own
   still walks, and a parent-link cycle the walk cannot reach
   neither enters the set nor hangs it - the visited set is
   what guarantees both. */
static SV *dd_descendants_sv(pTHX_ AV *rows_av, UV root) {
    HV *children = newHV();
    HV *seen = newHV();
    AV *queue = newAV();
    AV *found = newAV();
    I32 i;
    char key[32];
    for (i = 0; i <= av_len(rows_av); i++) {
        SV **row_slot = av_fetch(rows_av, i, 0);
        SV **pid_slot;
        SV **ppid_slot;
        HV *row;
        UV pid;
        UV ppid;
        SV **kids_slot;
        AV *kids;
        int keylen;
        if (row_slot == NULL || !SvROK(*row_slot)) continue;
        row = (HV *)SvRV(*row_slot);
        pid_slot = hv_fetch(row, "pid", 3, 0);
        ppid_slot = hv_fetch(row, "ppid", 4, 0);
        if (pid_slot == NULL || ppid_slot == NULL) continue;
        pid = SvUV(*pid_slot);
        ppid = SvUV(*ppid_slot);
        keylen = snprintf(key, sizeof(key), "%" UVuf, ppid);
        kids_slot = hv_fetch(children, key, keylen, 0);
        if (kids_slot != NULL) kids = (AV *)SvRV(*kids_slot);
        else {
            kids = newAV();
            hv_store(children, key, keylen, newRV_noinc((SV *)kids), 0);
        }
        av_push(kids, newSVuv(pid));
    }
    {
        int keylen = snprintf(key, sizeof(key), "%" UVuf, root);
        hv_store(seen, key, keylen, newSViv(1), 0);
    }
    av_push(queue, newSVuv(root));
    while (av_len(queue) >= 0) {
        SV *parent_sv = av_shift(queue);
        UV parent = SvUV(parent_sv);
        SV **kids_slot;
        int keylen;
        SvREFCNT_dec(parent_sv);
        keylen = snprintf(key, sizeof(key), "%" UVuf, parent);
        kids_slot = hv_fetch(children, key, keylen, 0);
        if (kids_slot == NULL) continue;
        {
            AV *kids = (AV *)SvRV(*kids_slot);
            I32 j;
            for (j = 0; j <= av_len(kids); j++) {
                SV **kid_slot = av_fetch(kids, j, 0);
                UV kid;
                int kidlen;
                if (kid_slot == NULL) continue;
                kid = SvUV(*kid_slot);
                kidlen = snprintf(key, sizeof(key), "%" UVuf, kid);
                if (hv_fetch(seen, key, kidlen, 0) != NULL) continue;
                hv_store(seen, key, kidlen, newSViv(1), 0);
                av_push(found, newSVuv(kid));
                av_push(queue, newSVuv(kid));
            }
        }
    }
    /* The three working structures are this function's own:
       their ownership never transfers, so they are released
       here, at the one point where every use of them is
       complete - left standing, they and everything they hold
       leaked on every call (Q's finding on PR 338, measured at
       kilobytes per call against the census refresh's
       once-a-second use). found alone transfers, into the
       return value. */
    SvREFCNT_dec((SV *)children);
    SvREFCNT_dec((SV *)seen);
    SvREFCNT_dec((SV *)queue);
    return newRV_noinc((SV *)found);
}

/* process_table_capabilities(): { pidfd => 0|1,
   token_source => string } */
static SV *dd_capabilities_sv(pTHX) {
    HV *caps = newHV();
    int pidfd = 0;
    const char *source = "none";
#if defined(__linux__)
    pidfd = dd_pidfd_offered();
    source = "procfs stat starttime";
#elif defined(__APPLE__)
    source = "sysctl kinfo_proc start time";
#endif
    hv_store(caps, "pidfd", 5, newSViv(pidfd), 0);
    hv_store(caps, "token_source", 12, newSVpv(source, 0), 0);
    return newRV_noinc((SV *)caps);
}

/* validate_and_signal($pid, $token, $signal): { signalled =>
   0|1, form => 'pidfd'|'fallback', error => undef|string }.
   The process now holding the pid must be the very process
   the token was captured for: its fresh start token is read
   and compared before any signal. On Linux with pidfd the
   signal goes through a pidfd opened AFTER the comparison:
   the descriptor pins whoever holds the pid at open, so it
   closes only the window after the open, not the one between
   the comparison and the open - a pid recycled inside that
   first window is opened and signalled as the stranger it
   now is (issue 479; opening first and comparing the pinned
   process is the fix, and it needs its own pins). The
   fallback is the compare-then-kill pair, whose window is
   the whole gap. A token
   mismatch is a refusal, not an error; an exited process is
   an error and signals nothing. */
static SV *dd_validate_and_signal_sv(pTHX_ UV pid, const char *token, IV signum) {
    HV *result = newHV();
    const char *form = "fallback";
    char error_buf[160];
    const char *error = NULL;
    int signalled = 0;
#if defined(__linux__)
    if (dd_pidfd_offered()) form = "pidfd";
#endif
#if defined(__linux__) || defined(__APPLE__)
    {
        dd_proc_row row;
        if (!dd_proc_read_row(pid, &row)) {
            snprintf(error_buf, sizeof(error_buf),
                     "process %" UVuf " is not there to validate", pid);
            error = error_buf;
        }
        else if (strcmp(row.token, token) != 0) {
            /* A different process holds the pid now: refused. */
        }
#if defined(__linux__)
        else if (dd_pidfd_offered()) {
            long fd = syscall(SYS_pidfd_open, (pid_t)pid, 0);
            if (fd < 0) {
                snprintf(error_buf, sizeof(error_buf),
                         "unable to open a pidfd for process %" UVuf ": %s",
                         pid, strerror(errno));
                error = error_buf;
            }
            else {
                if (syscall(SYS_pidfd_send_signal, (int)fd, (int)signum, NULL, 0) == 0) {
                    signalled = 1;
                }
                else {
                    snprintf(error_buf, sizeof(error_buf),
                             "unable to signal process %" UVuf " through its pidfd: %s",
                             pid, strerror(errno));
                    error = error_buf;
                }
                close((int)fd);
            }
        }
#endif
        else {
            if (kill((pid_t)pid, (int)signum) == 0) {
                signalled = 1;
            }
            else {
                snprintf(error_buf, sizeof(error_buf),
                         "unable to signal process %" UVuf ": %s",
                         pid, strerror(errno));
                error = error_buf;
            }
        }
    }
#else
    error = "no process table token on this platform";
    (void)pid;
    (void)token;
    (void)signum;
#endif
    hv_store(result, "signalled", 9, newSViv(signalled), 0);
    hv_store(result, "form", 4, newSVpv(form, 0), 0);
    if (error != NULL) hv_store(result, "error", 5, newSVpv(error, 0), 0);
    else hv_store(result, "error", 5, newSV(0), 0);
    return newRV_noinc((SV *)result);
}

#endif

