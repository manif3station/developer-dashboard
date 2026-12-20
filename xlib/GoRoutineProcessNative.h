#ifndef DEVELOPER_DASHBOARD_GOROUTINE_PROCESS_NATIVE_H
#define DEVELOPER_DASHBOARD_GOROUTINE_PROCESS_NATIVE_H

#include <stdlib.h>
#include <string.h>
#include <limits.h>
#ifdef _WIN32
#  include <windows.h>
#  include <aclapi.h>
#  include <sddl.h>
#  include <wchar.h>
#  include <io.h>
#  include <fcntl.h>
#else
#  include <spawn.h>
#  include <sys/types.h>
#  include <sys/wait.h>
#  include <signal.h>
#  include <errno.h>
#  include <fcntl.h>
#  include <unistd.h>
#  include <stdio.h>
#  include <dirent.h>
#  ifdef __linux__
#    include <sys/syscall.h>
#  endif
extern char **environ;
#endif

static SV *dd_option_sv(pTHX_ HV *options, const char *name) {
    SV **slot = hv_fetch(options, name, (I32)strlen(name), 0);
    if (slot == NULL || !SvOK(*slot)) return NULL;
    if (SvROK(*slot)) croak("GoRoutine process option '%s' must be a scalar", name);
    return *slot;
}

#ifndef _WIN32
static const char *dd_option_text(pTHX_ HV *options, const char *name) {
    SV *slot = dd_option_sv(aTHX_ options, name);
    if (slot == NULL) return NULL;
    STRLEN len = 0;
    const char *text = SvPVbyte(slot, len);
    if (memchr(text, '\0', len) != NULL)
        croak("GoRoutine process option '%s' contains a NUL byte", name);
    return text;
}
#endif

static int dd_option_flag(pTHX_ HV *options, const char *name) {
    SV **slot = hv_fetch(options, name, (I32)strlen(name), 0);
    if (slot == NULL || !SvOK(*slot)) return 0;
    if (SvROK(*slot)) croak("GoRoutine process option '%s' must be a scalar", name);
    return SvTRUE(*slot) ? 1 : 0;
}

/* The child pipe registry (issue 272 part 1, widened by issue
   595): when a spawn takes the stdin_pipe option the parent
   keeps that pipe's write end, and when it takes stdout_pipe
   the parent keeps that pipe's read end, each held here against
   the child's pid and the pipe's kind, so the caller can write
   to the child's stdin, read what the child wrote, and close
   either end. A kept end is created non-inheritable (and
   close-on-exec on POSIX), so no child ever inherits another
   child's end - a kept stdout read end inherited anywhere
   would not delay end of file, but a kept end of either kind
   is the parent's alone on principle. The lock is a statically
   initialised mutex on both platforms, because spawns, reads
   and writes can arrive from more than one engine routine. An
   entry carries a reference count: a reader or writer acquires
   the entry and works against it while the count holds the end
   open, and the close call unlinks the entry and closes the
   end at once only when no one holds it - otherwise the last
   release closes it. An end can therefore never be closed, or
   its descriptor reused, under an in-flight read or write. */
#define DD_PIPE_STDIN 0
#define DD_PIPE_STDOUT 1
/* One read, either direction, moves at most this much: the
   capacity both platforms' pipes present here (the POSIX
   default and the size the Windows named pipes are created
   at), so one call can drain a full pipe and a caller loops
   while bytes keep coming. */
#define DD_PIPE_READ_CAPACITY 65536
#ifdef _WIN32
typedef HANDLE dd_pipe_end;
static SRWLOCK dd_pipe_lock = SRWLOCK_INIT;
#  define DD_PIPE_LOCK AcquireSRWLockExclusive(&dd_pipe_lock)
#  define DD_PIPE_UNLOCK ReleaseSRWLockExclusive(&dd_pipe_lock)
#else
typedef int dd_pipe_end;
#  include <pthread.h>
static pthread_mutex_t dd_pipe_lock = PTHREAD_MUTEX_INITIALIZER;
#  define DD_PIPE_LOCK pthread_mutex_lock(&dd_pipe_lock)
#  define DD_PIPE_UNLOCK pthread_mutex_unlock(&dd_pipe_lock)
#endif

typedef struct dd_pipe_entry {
    UV pid;
    int kind;
    dd_pipe_end end;
    /* Windows only (issue 595): the real random named-pipe name
       this end was created under and whether that creation
       carried PIPE_REJECT_REMOTE_CLIENTS, kept so the pipe
       security report can name the live pipe it reads the
       descriptor back from. NULL and 0 on POSIX, where the
       pipe has no name. */
    char *name;
    int reject_remote_clients;
    long refs;
    int closing;
    struct dd_pipe_entry *next;
} dd_pipe_entry;

static dd_pipe_entry *dd_pipe_entries = NULL;

static void dd_pipe_close_end(dd_pipe_end end) {
#ifdef _WIN32
    CloseHandle(end);
#else
    close(end);
#endif
}

static void dd_pipe_register(UV pid, int kind, dd_pipe_end end,
                             const char *name, int reject_remote_clients) {
    dd_pipe_entry *entry = (dd_pipe_entry *)malloc(sizeof(dd_pipe_entry));
    char *name_copy = NULL;
    if (entry != NULL && name != NULL) {
        size_t length = strlen(name) + 1;
        name_copy = (char *)malloc(length);
        if (name_copy != NULL) memcpy(name_copy, name, length);
    }
    if (entry == NULL || (name != NULL && name_copy == NULL)) {
        free(entry);
        dd_pipe_close_end(end);
        croak("out of memory registering a GoRoutine child pipe");
    }
    entry->pid = pid;
    entry->kind = kind;
    entry->end = end;
    entry->name = name_copy;
    entry->reject_remote_clients = reject_remote_clients;
    entry->refs = 0;
    entry->closing = 0;
    DD_PIPE_LOCK;
    entry->next = dd_pipe_entries;
    dd_pipe_entries = entry;
    DD_PIPE_UNLOCK;
}

static dd_pipe_entry *dd_pipe_acquire(UV pid, int kind) {
    dd_pipe_entry *found = NULL;
    DD_PIPE_LOCK;
    for (dd_pipe_entry *entry = dd_pipe_entries; entry != NULL; entry = entry->next) {
        if (entry->pid == pid && entry->kind == kind) { entry->refs++; found = entry; break; }
    }
    DD_PIPE_UNLOCK;
    return found;
}

static void dd_pipe_release(dd_pipe_entry *entry) {
    int close_now = 0;
    DD_PIPE_LOCK;
    entry->refs--;
    if (entry->refs == 0 && entry->closing) close_now = 1;
    DD_PIPE_UNLOCK;
    if (close_now) {
        dd_pipe_close_end(entry->end);
        free(entry->name);
        free(entry);
    }
}

static int dd_pipe_close(UV pid, int kind) {
    int found = 0;
    int close_now = 0;
    dd_pipe_end end = (dd_pipe_end)0;
    DD_PIPE_LOCK;
    dd_pipe_entry **link = &dd_pipe_entries;
    while (*link != NULL) {
        if ((*link)->pid == pid && (*link)->kind == kind) {
            dd_pipe_entry *entry = *link;
            *link = entry->next;
            entry->closing = 1;
            end = entry->end;
            if (entry->refs == 0) {
                free(entry->name);
                free(entry);
                close_now = 1;
            }
            found = 1;
            break;
        }
        link = &(*link)->next;
    }
    DD_PIPE_UNLOCK;
    if (close_now) dd_pipe_close_end(end);
    return found;
}

/* The nonblocking pipe read and write, one shape on both
   platforms (issue 595). A read answers the byte count, 0 for
   end of input, or -1 with *error_out holding an errno value:
   EAGAIN when nothing stands ready, so the call never waits.
   A write answers the count moved, which may be short, or -1
   the same way: EAGAIN when the pipe is full, EPIPE when the
   other end is gone. The parent's stdout read and the child's
   own stdin and stdout all travel through these two, so the
   two ends of one conversation cannot drift into different
   contracts. The parent's stdin write keeps its own overlapped
   Windows road in the XS, because that end is created
   overlapped; every end these two serve is synchronous. */
#ifdef _WIN32
/* Peek and read are one step under one lock: two readers of
   the one end must never both be told the same bytes stand
   ready, or the second synchronous read would wait for bytes
   the first already took. The lock is held only across a peek
   and a read of bytes already standing in the pipe, never
   across a wait, so it cannot hold a caller up. */
static SRWLOCK dd_pipe_read_lock = SRWLOCK_INIT;

static long dd_pipe_read_once(dd_pipe_end end, char *buffer, size_t capacity,
                              int *error_out) {
    long result;
    DWORD available = 0;
    AcquireSRWLockExclusive(&dd_pipe_read_lock);
    if (!PeekNamedPipe(end, NULL, 0, NULL, &available, NULL)) {
        DWORD error = GetLastError();
        if (error == ERROR_BROKEN_PIPE || error == ERROR_PIPE_NOT_CONNECTED) {
            /* The writing end is closed and the pipe drained:
               end of input. Bytes still standing would have
               been reported by the peek instead. */
            result = 0;
        }
        else if (error == ERROR_INVALID_HANDLE
                 && GetFileType(end) != FILE_TYPE_PIPE
                 && GetFileType(end) != FILE_TYPE_UNKNOWN) {
            /* Not a pipe at all: a child's own stdin can be a
               file or NUL where no pipe was spawned, and
               neither can make a read wait. A console can, so
               a console answers would-block rather than
               reading a line nobody has typed. */
            DWORD console_mode = 0;
            DWORD count = 0;
            if (GetConsoleMode(end, &console_mode)) {
                *error_out = EAGAIN;
                result = -1;
            }
            else if (ReadFile(end, buffer, (DWORD)capacity, &count, NULL)) {
                result = (long)count;
            }
            else {
                *error_out = EIO;
                result = -1;
            }
        }
        else {
            *error_out = error == ERROR_INVALID_HANDLE ? EBADF : EIO;
            result = -1;
        }
    }
    else if (available == 0) {
        *error_out = EAGAIN;
        result = -1;
    }
    else {
        DWORD count = 0;
        DWORD wanted = available < (DWORD)capacity ? available : (DWORD)capacity;
        if (ReadFile(end, buffer, wanted, &count, NULL)) {
            /* A zero count for bytes the peek just saw is the
               writer closing between the two calls with
               nothing left: end of input, not would-block. */
            result = (long)count;
        }
        else if (GetLastError() == ERROR_BROKEN_PIPE) {
            result = 0;
        }
        else {
            *error_out = EIO;
            result = -1;
        }
    }
    ReleaseSRWLockExclusive(&dd_pipe_read_lock);
    return result;
}

static long dd_pipe_write_once(dd_pipe_end end, const char *data, size_t length,
                               int *error_out) {
    DWORD count = 0;
    if (length == 0) return 0;
    if (GetFileType(end) == FILE_TYPE_PIPE) {
        /* The child's stdout pipe is synchronous, so that an
           ordinary print to it still works; PIPE_NOWAIT is what
           makes this write answer at once instead of waiting
           for room. The mode is sticky, as O_NONBLOCK is on
           POSIX: once a process writes its stdout this way,
           that stdout is nonblocking, and buffered prints must
           not be mixed into it. A pipe handle that refuses the
           mode (a socket answers FILE_TYPE_PIPE too) is an
           error, never a silent blocking write. */
        DWORD mode = PIPE_READMODE_BYTE | PIPE_NOWAIT;
        if (!SetNamedPipeHandleState(end, &mode, NULL, NULL)) {
            *error_out = EIO;
            return -1;
        }
    }
    /* One call moves at most one pipe capacity (issue 595):
       a frame past the buffer is the caller's loop over short
       counts, never one write the pipe cannot take whole. */
    if (length > DD_PIPE_READ_CAPACITY) length = DD_PIPE_READ_CAPACITY;
    if (!WriteFile(end, data, (DWORD)length, &count, NULL)) {
        DWORD error = GetLastError();
        if (error == ERROR_NO_DATA) {
            /* A nowait byte pipe with no room answers
               ERROR_NO_DATA where it does not succeed short:
               that is a full pipe, would-block, and the caller
               keeps the remainder for the next slice. Reading
               it as a dead reader (the old rule) killed a
               generation whose only fault was a frame past
               64 KiB beside a slow reader. A reader truly gone
               answers ERROR_BROKEN_PIPE below, and the stdin
               end of file ends the generation besides. */
            *error_out = EAGAIN;
        }
        else if (error == ERROR_BROKEN_PIPE
                 || error == ERROR_PIPE_NOT_CONNECTED) {
            *error_out = EPIPE;
        }
        else if (error == ERROR_INVALID_HANDLE) *error_out = EBADF;
        else *error_out = EIO;
        return -1;
    }
    if (count == 0) {
        /* A full nowait pipe accepts nothing and still succeeds:
           that is would-block, never a defined zero a caller
           could read as a write of nothing. */
        *error_out = EAGAIN;
        return -1;
    }
    return (long)count;
}
#else
static long dd_pipe_read_once(dd_pipe_end end, char *buffer, size_t capacity,
                              int *error_out) {
    for (;;) {
        ssize_t count = read(end, buffer, capacity);
        if (count >= 0) return (long)count;
        if (errno == EINTR) continue;
        *error_out = errno;
        return -1;
    }
}

static long dd_pipe_write_once(dd_pipe_end end, const char *data, size_t length,
                               int *error_out) {
    /* SIGPIPE is blocked for the duration of the write: a dead
       reader must come back as EPIPE, never as a signal that
       kills the calling process. A pending SIGPIPE raised by
       this write is consumed before the mask is restored. */
    sigset_t block_set, old_set;
    ssize_t written;
    int error;
    if (length == 0) return 0;
    sigemptyset(&block_set);
    sigaddset(&block_set, SIGPIPE);
    pthread_sigmask(SIG_BLOCK, &block_set, &old_set);
    /* The count handed to write is bounded at SSIZE_MAX,
       mirroring the Windows branch's bound: past it the call
       fails EINVAL instead of writing what fits, and this
       surface's contract is a partial count for a short write,
       never an error for a long one. */
    if (length > (size_t)SSIZE_MAX) length = (size_t)SSIZE_MAX;
    do {
        written = write(end, data, length);
        error = errno;
    } while (written < 0 && error == EINTR);
    if (written < 0 && error == EPIPE) {
        /* Drain a SIGPIPE left pending by the failed write before
           the mask is restored, or it is delivered on the restore
           and kills the caller. sigtimedwait is not portable -
           macOS, a supported platform, has no such call - so the
           Linux build keeps the timed drain and the other POSIX
           builds take the same consumption by another route:
           sigpending names what is waiting, and sigwait takes a
           pending SIGPIPE synchronously. */
#if defined(__linux__)
        struct timespec zero;
        zero.tv_sec = 0;
        zero.tv_nsec = 0;
        while (sigtimedwait(&block_set, NULL, &zero) > 0) { }
#else
        sigset_t pending;
        if (sigpending(&pending) == 0
            && sigismember(&pending, SIGPIPE) == 1) {
            int drained;
            sigwait(&block_set, &drained);
        }
#endif
    }
    pthread_sigmask(SIG_SETMASK, &old_set, NULL);
    if (written < 0) {
        *error_out = error;
        return -1;
    }
    return (long)written;
}

/* A child's own standard descriptor made nonblocking, in
   place: the pipe end it was spawned with is blocking, so an
   ordinary read or print still works, and the first
   nonblocking call is what changes it. The change is sticky,
   as PIPE_NOWAIT is on Windows. Returns 1, or 0 with
   *error_out holding the errno. */
static int dd_own_descriptor_nonblocking(int descriptor, int *error_out) {
    int flags = fcntl(descriptor, F_GETFL, 0);
    if (flags < 0) { *error_out = errno; return 0; }
    if (!(flags & O_NONBLOCK)
        && fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) < 0) {
        *error_out = errno;
        return 0;
    }
    return 1;
}
#endif

#ifdef _WIN32
/* The Job Object registry (issue 313 D2): a spawn that takes
   the job_object option runs inside a Job Object created for
   it alone, the process assigned before it runs free, so the
   job's membership is the command's whole process tree,
   including any member that leaves the process group - the
   escape the group signal cannot reach. The job is created
   with KILL_ON_JOB_CLOSE, so closing the last handle ends
   whatever membership remains; the registry holds the handle
   against the leader's pid until the leader is reaped or
   released, and termination goes to the whole membership
   through TerminateJobObject. The lock is its own SRWLOCK,
   statically initialised like the stdin registry's. */
static SRWLOCK dd_job_lock = SRWLOCK_INIT;

/* Issue 595 widens the entry to the held process handle:
   every Windows spawn keeps the hProcess CreateProcess itself
   answered, job or no job, until the child is collected. The
   pid therefore cannot be reissued under us, and inspection,
   waiting and termination of a held child act on that handle
   (or its job) alone - never on OpenProcess of a bare pid,
   which is the reuse road. The Perl registry already held a
   reopened handle per child for the same lifetime, so this
   keeps no child alive longer than the standing contract; it
   only holds the original handle, with no reopen race. A pid
   this process never spawned has no entry and keeps the
   standing OpenProcess road in the XS. */
typedef struct dd_job_entry {
    UV pid;
    HANDLE job;
    HANDLE process;
    struct dd_job_entry *next;
} dd_job_entry;

static dd_job_entry *dd_job_entries = NULL;

/* Registers a job against its leader's pid. Returns 0 on the
   allocation failure WITHOUT croaking: the caller is mid-spawn,
   with a suspended child and open handles standing, and a croak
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

/* Terminate a held child: over its job's whole membership
   where a job stands, else over the held process handle
   itself. Answers 1 terminated, 0 held but the call refused
   (a child already exited, above all), -1 not held here. A
   held pid never falls through to a bare-pid open, whatever
   the call answered. */
static int dd_job_terminate(UV pid, DWORD code) {
    int terminated = -1;
    AcquireSRWLockExclusive(&dd_job_lock);
    for (dd_job_entry *entry = dd_job_entries; entry != NULL; entry = entry->next) {
        if (entry->pid == pid) {
            /* The lock is held across the call on purpose: the
               handle is borrowed from the registry, and releasing
               first would let dd_job_close unlink and close it -
               the call would then act on a closed, possibly
               recycled handle. Neither terminate call blocks,
               and the lock is a leaf held elsewhere only for list
               surgery. */
            terminated = entry->job != NULL
                ? (TerminateJobObject(entry->job, code) ? 1 : 0)
                : (TerminateProcess(entry->process, code) ? 1 : 0);
            break;
        }
    }
    ReleaseSRWLockExclusive(&dd_job_lock);
    return terminated;
}

/* A duplicate of a held child's process handle, for a wait or
   an inspection that must not hold the registry lock - an
   unbounded wait under it would block the very termination
   that ends the child. The duplicate is made under the lock,
   so it is the same process object whatever a concurrent
   collection does to the entry, and the caller closes it.
   Answers NULL with *held set: 0 where this process never
   spawned the pid, 1 where it did and the duplicate failed. */
static HANDLE dd_held_process_handle(UV pid, int *held) {
    HANDLE copy = NULL;
    *held = 0;
    AcquireSRWLockExclusive(&dd_job_lock);
    for (dd_job_entry *entry = dd_job_entries; entry != NULL; entry = entry->next) {
        if (entry->pid == pid) {
            *held = 1;
            if (!DuplicateHandle(GetCurrentProcess(), entry->process,
                                 GetCurrentProcess(), &copy, 0, FALSE,
                                 DUPLICATE_SAME_ACCESS))
                copy = NULL;
            break;
        }
    }
    ReleaseSRWLockExclusive(&dd_job_lock);
    return copy;
}

static int dd_job_close(UV pid) {
    HANDLE job = NULL;
    HANDLE process = NULL;
    AcquireSRWLockExclusive(&dd_job_lock);
    dd_job_entry **link = &dd_job_entries;
    while (*link != NULL) {
        if ((*link)->pid == pid) {
            dd_job_entry *entry = *link;
            *link = entry->next;
            job = entry->job;
            process = entry->process;
            free(entry);
            break;
        }
        link = &(*link)->next;
    }
    ReleaseSRWLockExclusive(&dd_job_lock);
    /* The job first, so KILL_ON_JOB_CLOSE ends any member
       still standing while the leader's own handle stands. */
    if (job != NULL) CloseHandle(job);
    if (process != NULL) CloseHandle(process);
    return job != NULL ? 1 : 0;
}
#endif

#ifndef _WIN32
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
#endif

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
    char **result;
    size_t count = 0;
    size_t capacity;

    if (slot == NULL) return environ;
    if (!SvROK(*slot) || SvTYPE(SvRV(*slot)) != SVt_PVHV)
        croak("GoRoutine process option 'env' must be a hash reference");

    while (environ[count] != NULL) ++count;
    capacity = count + (size_t)HvTOTALKEYS((HV *)SvRV(*slot)) + 1;
    result = (char **)calloc(capacity, sizeof(char *));
    if (result == NULL) croak("out of memory copying child environment");

    for (size_t i = 0; i < count; ++i) {
        result[i] = strdup(environ[i]);
        if (result[i] == NULL) {
            dd_child_environment_free(result);
            croak("out of memory copying child environment");
        }
    }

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
/* The bounded wide spawn (issue 595). One spawn function
   stands, so its argv, working directory and redirect roads
   cross to UTF-16 here and CreateProcessW / CreateFileW take
   them whole: a home or a road no ANSI codepage can name is
   served, never mangled into a mojibake sibling. The byte
   contract is the product's own: a flagged string is
   characters, encoded UTF-8 once by SvPVutf8 and converted
   strict; an unflagged string is disk bytes, which this
   product writes as UTF-8, so strict UTF-8 is tried first
   and only bytes that are no UTF-8 at all fall back to the
   ANSI codepage - exactly what the A calls did with them, so
   a legacy DBCS or Latin-1 road keeps its meaning. ASCII is
   identity either way. What this cannot do is named: the
   child's own C runtime still narrows its command line to
   the ANSI codepage, so a non-ANSI argument inside a child
   perl is that child's limit; the roads the operating system
   itself walks - the executable, the working directory, the
   redirects - are whole, and the companion's argv carries
   library roads only, its home riding the hello frame. */
static WCHAR *dd_wide_bytes(const char *text, STRLEN length,
                            UINT codepage, DWORD flags) {
    WCHAR *wide;
    int count;
    if (length == 0) {
        wide = (WCHAR *)malloc(sizeof(WCHAR));
        if (wide != NULL) wide[0] = L'\0';
        return wide;
    }
    if (length > (STRLEN)INT_MAX) return NULL;
    count = MultiByteToWideChar(codepage, flags, text, (int)length, NULL, 0);
    if (count <= 0) return NULL;
    wide = (WCHAR *)malloc(((size_t)count + 1) * sizeof(WCHAR));
    if (wide == NULL) return NULL;
    if (MultiByteToWideChar(codepage, flags, text, (int)length,
                            wide, count) != count) {
        free(wide);
        return NULL;
    }
    wide[count] = L'\0';
    return wide;
}

/* One scalar wide, or NULL where it carries a NUL or will not
   convert: the caller is mid-spawn with the rest standing, so
   the croak is the caller's after its own cleanup. */
static WCHAR *dd_wide_sv(pTHX_ SV *scalar) {
    STRLEN length = 0;
    const char *text;
    WCHAR *wide;
    if (SvUTF8(scalar)) {
        text = SvPVutf8(scalar, length);
        if (memchr(text, '\0', length) != NULL) return NULL;
        return dd_wide_bytes(text, length, CP_UTF8, MB_ERR_INVALID_CHARS);
    }
    text = SvPVbyte(scalar, length);
    if (memchr(text, '\0', length) != NULL) return NULL;
    wide = dd_wide_bytes(text, length, CP_UTF8, MB_ERR_INVALID_CHARS);
    if (wide != NULL) return wide;
    return dd_wide_bytes(text, length, CP_ACP, 0);
}

static void dd_free_wide_argv(WCHAR **argv, I32 argc) {
    I32 i;
    if (argv == NULL) return;
    for (i = 0; i < argc; i++) free(argv[i]);
    free(argv);
}

/* Everything one wide spawn allocated, freed in one place so
   no failure path below can leak a road another path freed. */
static void dd_free_wide_spawn(WCHAR **argv, I32 argc, WCHAR *line,
                               WCHAR *cwd, WCHAR *stdin_path,
                               WCHAR *stdout_path, WCHAR *stderr_path) {
    dd_free_wide_argv(argv, argc);
    free(line);
    free(cwd);
    free(stdin_path);
    free(stdout_path);
    free(stderr_path);
}

static WCHAR **dd_wide_argv_from_av(pTHX_ AV *array, I32 *argc_out) {
    I32 last = av_len(array);
    WCHAR **argv;
    I32 index;
    if (last < 0) croak("GoRoutine spawn requires a non-empty argv array");
    if ((UV)last > (UV)(SIZE_MAX / sizeof(WCHAR *)) - 1)
        croak("GoRoutine argv array is too large");
    argv = (WCHAR **)calloc((size_t)last + 2, sizeof(WCHAR *));
    if (argv == NULL) croak("out of memory building GoRoutine argv");
    for (index = 0; index <= last; ++index) {
        SV **slot = av_fetch(array, index, 0);
        if (slot == NULL || !SvOK(*slot) || SvROK(*slot)) {
            dd_free_wide_argv(argv, last + 1);
            croak("GoRoutine argv[%ld] must be a defined scalar", (long)index);
        }
        argv[index] = dd_wide_sv(aTHX_ *slot);
        if (argv[index] == NULL) {
            dd_free_wide_argv(argv, last + 1);
            croak("GoRoutine argv[%ld] contains a NUL byte or will not convert to UTF-16",
                  (long)index);
        }
    }
    argv[last + 1] = NULL;
    *argc_out = last + 1;
    return argv;
}

/* The command line, the standing quoting algorithm over wide
   characters (every special is ASCII). CreateProcess takes
   at most 32767 characters including the terminator, and a
   line past it is refused here by length, loud in the
   caller's croak, never handed over to be truncated or to
   fail with a bare parameter error: answers NULL with
   *length_out holding the true length where the bound is
   the fault, and NULL with 0 where allocation is. */
static WCHAR *dd_windows_command_line(WCHAR **argv, I32 argc,
                                      size_t *length_out) {
    size_t capacity = 1;
    WCHAR *line;
    WCHAR *out;
    *length_out = 0;
    for (I32 i = 0; i < argc; ++i) {
        size_t len = wcslen(argv[i]);
        if (len > (SIZE_MAX - capacity - 4) / 2) return NULL;
        capacity += (len * 2) + 4;
    }
    if (capacity > SIZE_MAX / sizeof(WCHAR)) return NULL;
    line = (WCHAR *)malloc(capacity * sizeof(WCHAR));
    if (line == NULL) return NULL;
    out = line;
    for (I32 i = 0; i < argc; ++i) {
        const WCHAR *arg = argv[i];
        int quote = *arg == L'\0' || wcspbrk(arg, L" \t\n\v\"") != NULL;
        size_t slashes = 0;
        if (i) *out++ = L' ';
        if (quote) *out++ = L'"';
        for (; *arg; ++arg) {
            if (*arg == L'\\') {
                ++slashes;
                continue;
            }
            if (*arg == L'"') {
                while (slashes--) { *out++ = L'\\'; *out++ = L'\\'; }
                *out++ = L'\\';
                *out++ = L'"';
                slashes = 0;
                continue;
            }
            while (slashes--) { *out++ = L'\\'; }
            slashes = 0;
            *out++ = *arg;
        }
        if (quote) {
            while (slashes--) { *out++ = L'\\'; *out++ = L'\\'; }
            *out++ = L'"';
        }
        else while (slashes--) { *out++ = L'\\'; }
    }
    *out = L'\0';
    if ((size_t)(out - line) >= 32767) {
        *length_out = (size_t)(out - line);
        free(line);
        return NULL;
    }
    return line;
}

static HANDLE dd_windows_redirect(const WCHAR *path, DWORD access) {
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
    return CreateFileW(path, access, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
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
   The CreateProcess failure block already closed all three; the
   earlier croak paths below must do the same, or the already-opened
   handles leak. (Q review 5979186129 on PR #82.) The roads arrive
   as presence flags: they are wide now, and only whether one was
   given judges here. */
static void
dd_close_spawn_redirects(HANDLE child_in, HANDLE child_out, HANDLE child_err,
                         int stdin_path, int stdout_path, int stderr_path)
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

/* The named pipe's own security (issue 595). A NULL
   descriptor gave every spawn pipe the default DACL, which
   other local users can open where they learn the name; the
   random name and the one instance are defence in depth, not
   the lock. Every pipe is now created with a protected DACL
   allowing the current token's user alone, that user as
   owner, and PIPE_REJECT_REMOTE_CLIENTS, so no other local
   user and no remote client can reach a control channel.
   The child is the same user by construction, so its end
   opens under the same ACE. Built fresh per pipe and freed
   once CreateNamedPipe has taken its copy. */
#ifndef PIPE_REJECT_REMOTE_CLIENTS
#  define PIPE_REJECT_REMOTE_CLIENTS 0x00000008
#endif
typedef struct dd_pipe_security {
    SECURITY_DESCRIPTOR descriptor;
    ACL *acl;
    void *token_user;
} dd_pipe_security;

static void dd_pipe_security_free(dd_pipe_security *security) {
    free(security->acl);
    free(security->token_user);
    security->acl = NULL;
    security->token_user = NULL;
}

static int dd_current_user_security(dd_pipe_security *security, DWORD *error) {
    HANDLE token = NULL;
    DWORD size = 0;
    PSID user;
    DWORD acl_size;
    security->acl = NULL;
    security->token_user = NULL;
    *error = ERROR_SUCCESS;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token)) {
        *error = GetLastError();
        return 0;
    }
    if (!GetTokenInformation(token, TokenUser, NULL, 0, &size)
        && GetLastError() != ERROR_INSUFFICIENT_BUFFER) {
        *error = GetLastError();
        CloseHandle(token);
        return 0;
    }
    security->token_user = malloc(size == 0 ? 1 : size);
    if (security->token_user == NULL
        || !GetTokenInformation(token, TokenUser, security->token_user,
                                size, &size)) {
        *error = security->token_user == NULL
            ? ERROR_NOT_ENOUGH_MEMORY : GetLastError();
        CloseHandle(token);
        dd_pipe_security_free(security);
        return 0;
    }
    CloseHandle(token);
    user = ((TOKEN_USER *)security->token_user)->User.Sid;
    acl_size = sizeof(ACL) + sizeof(ACCESS_ALLOWED_ACE) - sizeof(DWORD)
        + GetLengthSid(user);
    security->acl = (ACL *)malloc(acl_size);
    if (security->acl == NULL
        || !InitializeAcl(security->acl, acl_size, ACL_REVISION)
        || !AddAccessAllowedAce(security->acl, ACL_REVISION,
                                GENERIC_ALL, user)
        || !InitializeSecurityDescriptor(&security->descriptor,
                                         SECURITY_DESCRIPTOR_REVISION)
        || !SetSecurityDescriptorOwner(&security->descriptor, user, FALSE)
        || !SetSecurityDescriptorDacl(&security->descriptor, TRUE,
                                      security->acl, FALSE)
        || !SetSecurityDescriptorControl(&security->descriptor,
                                         SE_DACL_PROTECTED,
                                         SE_DACL_PROTECTED)) {
        *error = security->acl == NULL
            ? ERROR_NOT_ENOUGH_MEMORY : GetLastError();
        dd_pipe_security_free(security);
        return 0;
    }
    return 1;
}

/* The descriptor standing on a held pipe handle, read back
   from the operating system and answered as SDDL (issue
   595): GetSecurityInfo on the handle itself, owner and
   DACL, converted whole - never the string the creation
   intended, so a report cannot agree with itself where the
   kernel holds something else. The caller frees the string
   with LocalFree. NULL with *error set where the read or
   the conversion refused. */
static char *dd_pipe_sddl(HANDLE end, DWORD *error) {
    PSECURITY_DESCRIPTOR descriptor = NULL;
    char *sddl = NULL;
    DWORD status = GetSecurityInfo(
        end, SE_KERNEL_OBJECT,
        OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
        NULL, NULL, NULL, NULL, &descriptor);
    if (status != ERROR_SUCCESS) {
        *error = status;
        return NULL;
    }
    if (!ConvertSecurityDescriptorToStringSecurityDescriptorA(
            descriptor, SDDL_REVISION_1,
            OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
            &sddl, NULL)) {
        *error = GetLastError();
        LocalFree(descriptor);
        return NULL;
    }
    LocalFree(descriptor);
    *error = ERROR_SUCCESS;
    return sddl;
}

/* One child pipe on Windows, either direction (issue 272 part
   1 for stdin, issue 595 for stdout): a named pipe under a name
   unique to this spawn and unguessable - the process id, a
   process-wide counter and the tick count make it unique, and
   sixteen bytes from the platform's cryptographic generator,
   hex encoded, make it unpredictable, so no local process can
   pre-create the name to block the spawn, or open the far end
   of a conversation that is not its own. The parent's end is
   created non-inheritable, so no other child can inherit it;
   the child's end is opened inheritable and synchronous, so
   the child's ordinary reads and prints on it work exactly as
   they would on an anonymous pipe. The stdin parent end is
   overlapped from birth, because an anonymous pipe's handle
   cannot be reopened for overlapped use - the endpoint admits
   one open at a time and answers a reopen busy - and the
   overlapped write is how write_stdin answers without waiting.
   The stdout parent end needs no such thing: a peek names the
   bytes standing ready and a synchronous read takes exactly
   those, so it is created plain. The buffer is sized to the
   capacity the POSIX side presents by default (65536 bytes):
   a write larger than the buffer cannot complete while the
   other end is not reading, so at the anonymous pipe's 4096
   default an 8192-byte write into an empty pipe came back as
   would-block with nothing accepted, where POSIX accepts it
   whole. At this size a write the pipe can hold is accepted
   whole, and would-block is reported only once the pipe is
   genuinely full. Answers 1 with both ends standing, or 0
   with nothing left open and the failure named in full in the
   caller's buffer: the caller is mid-spawn, with the other
   pipe and the command line standing, so the croak is the
   caller's after its own cleanup. */
static int dd_windows_child_pipe(const char *kind, DWORD parent_access,
                                 DWORD child_access, const char *child_end_name,
                                 HANDLE *parent_end, HANDLE *child_end,
                                 char *name_out, size_t name_size,
                                 char *failure, size_t failure_size) {
    static volatile LONG dd_pipe_counter = 0;
    char pipe_name[160];
    char random_hex[33];
    unsigned char random_bytes[16];
    SECURITY_ATTRIBUTES parent_sa;
    SECURITY_ATTRIBUTES child_sa;
    LONG sequence = InterlockedIncrement(&dd_pipe_counter);
    int index;
    *parent_end = NULL;
    *child_end = NULL;
    if (!dd_pipe_name_random(random_bytes, sizeof(random_bytes))) {
        snprintf(failure, failure_size,
                 "unable to draw randomness for the GoRoutine child %s pipe name", kind);
        return 0;
    }
    for (index = 0; index < 16; index++)
        snprintf(random_hex + index * 2, 3, "%02x", random_bytes[index]);
    random_hex[32] = '\0';
    /* The formatted name is checked, not assumed: on truncation
       the spawn fails closed rather than continuing with a
       shortened name whose unguessable component is cut down. */
    if (snprintf(pipe_name, sizeof(pipe_name),
            "\\\\.\\pipe\\d2-goroutine-%s-%lu-%ld-%llu-%s", kind,
            (unsigned long)GetCurrentProcessId(), (long)sequence,
            (unsigned long long)GetTickCount64(), random_hex)
        >= (int)sizeof(pipe_name)) {
        snprintf(failure, failure_size,
                 "unable to format the GoRoutine child %s pipe name", kind);
        return 0;
    }
    if (strlen(pipe_name) + 1 > name_size) {
        snprintf(failure, failure_size,
                 "unable to format the GoRoutine child %s pipe name", kind);
        return 0;
    }
    memcpy(name_out, pipe_name, strlen(pipe_name) + 1);
    {
        dd_pipe_security security;
        DWORD security_error = ERROR_SUCCESS;
        if (!dd_current_user_security(&security, &security_error)) {
            snprintf(failure, failure_size,
                     "unable to secure GoRoutine child %s pipe for the current user alone (Windows error %lu)",
                     kind, (unsigned long)security_error);
            return 0;
        }
        parent_sa.nLength = sizeof(parent_sa);
        parent_sa.lpSecurityDescriptor = &security.descriptor;
        parent_sa.bInheritHandle = FALSE;
        *parent_end = CreateNamedPipeA(pipe_name, parent_access,
            PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT
                | PIPE_REJECT_REMOTE_CLIENTS,
            1, 65536, 65536, 0, &parent_sa);
        /* The kernel holds its own copy from here, success or
           failure, and the error is read by the caller below
           before anything else can set one - the frees here
           are this process's own heap and set none. */
        if (*parent_end == INVALID_HANDLE_VALUE) {
            DWORD error = GetLastError();
            dd_pipe_security_free(&security);
            *parent_end = NULL;
            snprintf(failure, failure_size,
                     "unable to create GoRoutine child %s pipe (Windows error %lu)",
                     kind, (unsigned long)error);
            return 0;
        }
        dd_pipe_security_free(&security);
    }
    child_sa.nLength = sizeof(child_sa);
    child_sa.lpSecurityDescriptor = NULL;
    child_sa.bInheritHandle = TRUE;
    *child_end = CreateFileA(pipe_name, child_access,
        FILE_SHARE_READ | FILE_SHARE_WRITE, &child_sa,
        OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (*child_end == INVALID_HANDLE_VALUE) {
        DWORD error = GetLastError();
        *child_end = NULL;
        CloseHandle(*parent_end);
        *parent_end = NULL;
        snprintf(failure, failure_size,
                 "unable to open GoRoutine child %s pipe %s end (Windows error %lu)",
                 kind, child_end_name, (unsigned long)error);
        return 0;
    }
    /* The child's end is already open, so the connect completes
       at once; ERROR_PIPE_CONNECTED is the success shape for a
       client that arrived before the connect call. The error is
       captured once, on the call's return: a second
       GetLastError read for the message could report a stale
       code. */
    if (!ConnectNamedPipe(*parent_end, NULL)) {
        DWORD error = GetLastError();
        if (error != ERROR_PIPE_CONNECTED) {
            CloseHandle(*child_end);
            CloseHandle(*parent_end);
            *child_end = NULL;
            *parent_end = NULL;
            snprintf(failure, failure_size,
                     "unable to connect GoRoutine child %s pipe (Windows error %lu)",
                     kind, (unsigned long)error);
            return 0;
        }
    }
    return 1;
}

/* Every pipe end this spawn still holds, closed and forgotten:
   the failure paths below stand at different points, with one
   pipe made or both, and a NULL end is one never made or
   already handed over. */
static void dd_close_spawn_pipes(HANDLE *ends, int count) {
    int i;
    for (i = 0; i < count; i++) {
        if (ends[i] != NULL) CloseHandle(ends[i]);
        ends[i] = NULL;
    }
}

static UV dd_spawn_process(pTHX_ AV *argv_array, HV *options) {
    I32 argc = 0;
    /* Wide whole, before any handle opens (issue 595): argv,
       the command line with its length judged, and every road
       the operating system walks. A line past the CreateProcess
       bound or a road that will not convert fails here, loud,
       with nothing started and nothing held. */
    WCHAR **argv = dd_wide_argv_from_av(aTHX_ argv_array, &argc);
    size_t line_length = 0;
    WCHAR *line = dd_windows_command_line(argv, argc, &line_length);
    WCHAR *cwd = NULL;
    WCHAR *stdout_path = NULL;
    WCHAR *stderr_path = NULL;
    WCHAR *stdin_path = NULL;
    if (line == NULL) {
        dd_free_wide_spawn(argv, argc, NULL, NULL, NULL, NULL, NULL);
        if (line_length > 0)
            croak("GoRoutine command line length %lu is past the Windows 32767 character bound; nothing was started and no road was truncated",
                  (unsigned long)line_length);
        croak("out of memory building GoRoutine command line");
    }
    {
        SV *cwd_sv = dd_option_sv(aTHX_ options, "cwd");
        SV *stdout_sv = dd_option_sv(aTHX_ options, "stdout");
        SV *stderr_sv = dd_option_sv(aTHX_ options, "stderr");
        SV *stdin_sv = dd_option_sv(aTHX_ options, "stdin");
        cwd = cwd_sv ? dd_wide_sv(aTHX_ cwd_sv) : NULL;
        stdout_path = stdout_sv ? dd_wide_sv(aTHX_ stdout_sv) : NULL;
        stderr_path = stderr_sv ? dd_wide_sv(aTHX_ stderr_sv) : NULL;
        stdin_path = stdin_sv ? dd_wide_sv(aTHX_ stdin_sv) : NULL;
        if ((cwd_sv && cwd == NULL) || (stdout_sv && stdout_path == NULL)
            || (stderr_sv && stderr_path == NULL)
            || (stdin_sv && stdin_path == NULL)) {
            dd_free_wide_spawn(argv, argc, line, cwd, stdin_path,
                               stdout_path, stderr_path);
            croak("GoRoutine spawn road contains a NUL byte or will not convert to UTF-16");
        }
    }
    int stdin_pipe = dd_option_flag(aTHX_ options, "stdin_pipe");
    int stdout_pipe = dd_option_flag(aTHX_ options, "stdout_pipe");
    int job_object = dd_option_flag(aTHX_ options, "job_object");
    STARTUPINFOEXW startup;
    PROCESS_INFORMATION process;
    /* As with the stdout/stderr redirects below, the stdin file handle
       must be inheritable or the child cannot read it. */
    SECURITY_ATTRIBUTES inherit_sa;
    inherit_sa.nLength = sizeof(inherit_sa);
    inherit_sa.lpSecurityDescriptor = NULL;
    inherit_sa.bInheritHandle = TRUE;
    /* The pipe shapes (issue 272 part 1, issue 595): a
       stdin_pipe child's stdin and a stdout_pipe child's
       stdout are pipes created here. The child's ends go to
       the child; the parent's ends, non-inheritable so no
       other child can inherit them, are registered against the
       pid at the end of a successful spawn, for write_stdin
       and close_stdin on the one and read_stdout and
       close_stdout on the other. The four ends stand in one
       array so every failure path below closes exactly the
       ends still held, whichever pipes were made. */
    HANDLE pipe_ends[4] = { NULL, NULL, NULL, NULL };
    char pipe_names[2][160] = { { '\0' }, { '\0' } };
    /* pipe_ends: 0 stdin parent write, 1 stdin child read,
       2 stdout parent read, 3 stdout child write. */
    if (stdin_pipe || stdout_pipe) {
        char failure[192];
        if ((stdin_pipe && !dd_windows_child_pipe(
                 "stdin", PIPE_ACCESS_OUTBOUND | FILE_FLAG_OVERLAPPED,
                 GENERIC_READ, "read", &pipe_ends[0], &pipe_ends[1],
                 pipe_names[0], sizeof(pipe_names[0]),
                 failure, sizeof(failure)))
            || (stdout_pipe && !dd_windows_child_pipe(
                 "stdout", PIPE_ACCESS_INBOUND,
                 GENERIC_WRITE, "write", &pipe_ends[2], &pipe_ends[3],
                 pipe_names[1], sizeof(pipe_names[1]),
                 failure, sizeof(failure)))) {
            dd_close_spawn_pipes(pipe_ends, 4);
            dd_free_wide_spawn(argv, argc, line, cwd, stdin_path, stdout_path, stderr_path);
            croak("%s", failure);
        }
    }
    HANDLE child_in = stdin_pipe ? pipe_ends[1]
        : stdin_path ? CreateFileW(stdin_path, GENERIC_READ,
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
        && wcscmp(stdout_path, stderr_path) == 0;
    HANDLE child_out = stdout_pipe ? pipe_ends[3]
        : dd_windows_redirect(stdout_path, GENERIC_WRITE);
    HANDLE child_err = same_redirect ? child_out
        : dd_windows_redirect(stderr_path, GENERIC_WRITE);
    if (stdin_path && child_in == INVALID_HANDLE_VALUE) {
        DWORD error = GetLastError();
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path != NULL, stdout_path != NULL, stderr_path != NULL);
        dd_close_spawn_pipes(pipe_ends, 4);
        dd_free_wide_spawn(argv, argc, line, cwd, stdin_path, stdout_path, stderr_path);
        croak("unable to open GoRoutine child stdin (Windows error %lu)", (unsigned long)error);
    }
    if (stdout_path && child_out == INVALID_HANDLE_VALUE) {
        DWORD error = GetLastError();
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path != NULL, stdout_path != NULL, stderr_path != NULL);
        dd_close_spawn_pipes(pipe_ends, 4);
        dd_free_wide_spawn(argv, argc, line, cwd, stdin_path, stdout_path, stderr_path);
        croak("unable to open GoRoutine child stdout (Windows error %lu)", (unsigned long)error);
    }
    if (stderr_path && child_err == INVALID_HANDLE_VALUE) {
        DWORD error = GetLastError();
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path != NULL, stdout_path != NULL, stderr_path != NULL);
        dd_close_spawn_pipes(pipe_ends, 4);
        dd_free_wide_spawn(argv, argc, line, cwd, stdin_path, stdout_path, stderr_path);
        croak("unable to open GoRoutine child stderr (Windows error %lu)", (unsigned long)error);
    }
    if (stdout_path && SetFilePointer(child_out, 0, NULL, FILE_END) == INVALID_SET_FILE_POINTER
        && GetLastError() != NO_ERROR) {
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path != NULL, stdout_path != NULL, stderr_path != NULL);
        dd_close_spawn_pipes(pipe_ends, 4);
        dd_free_wide_spawn(argv, argc, line, cwd, stdin_path, stdout_path, stderr_path);
        croak("unable to seek GoRoutine child stdout");
    }
    if (stderr_path && !same_redirect
        && SetFilePointer(child_err, 0, NULL, FILE_END) == INVALID_SET_FILE_POINTER
        && GetLastError() != NO_ERROR) {
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path != NULL, stdout_path != NULL, stderr_path != NULL);
        dd_close_spawn_pipes(pipe_ends, 4);
        dd_free_wide_spawn(argv, argc, line, cwd, stdin_path, stdout_path, stderr_path);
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
            (stdout_path || stdout_pipe) ? child_out : GetStdHandle(STD_OUTPUT_HANDLE),
            GENERIC_WRITE, !(stdout_path || stdout_pipe), &owned_handles[1], &list_error);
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
            stdin_path != NULL, stdout_path != NULL, stderr_path != NULL);
        dd_close_spawn_pipes(pipe_ends, 4);
        dd_free_wide_spawn(argv, argc, line, cwd, stdin_path, stdout_path, stderr_path);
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
        BOOL created = CreateProcessW(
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
                stdin_path != NULL, stdout_path != NULL, stderr_path != NULL);
            dd_close_spawn_pipes(pipe_ends, 4);
            dd_free_wide_spawn(argv, argc, line, cwd, stdin_path, stdout_path, stderr_path);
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
        HANDLE job = CreateJobObjectW(NULL, NULL);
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
                stdin_path != NULL, stdout_path != NULL, stderr_path != NULL);
            dd_close_spawn_pipes(pipe_ends, 4);
            dd_free_wide_spawn(argv, argc, line, cwd, stdin_path, stdout_path, stderr_path);
            croak("unable to assign GoRoutine child process to its job object (Windows error %lu)", (unsigned long)error);
        }
        if (!dd_job_register((UV)process.dwProcessId, job, process.hProcess)) {
            CloseHandle(job);
            TerminateProcess(process.hProcess, 127);
            CloseHandle(process.hThread);
            CloseHandle(process.hProcess);
            dd_close_spawn_redirects(child_in, child_out, child_err,
                stdin_path != NULL, stdout_path != NULL, stderr_path != NULL);
            dd_close_spawn_pipes(pipe_ends, 4);
            dd_free_wide_spawn(argv, argc, line, cwd, stdin_path, stdout_path, stderr_path);
            croak("unable to register GoRoutine child process job object");
        }
        ResumeThread(process.hThread);
    }
    else if (!dd_job_register((UV)process.dwProcessId, NULL,
                              process.hProcess)) {
        /* No registry, no held handle, and a child this process
           cannot prove its own is not left running on a bare
           pid (issue 595). */
        TerminateProcess(process.hProcess, 127);
        CloseHandle(process.hThread);
        CloseHandle(process.hProcess);
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path != NULL, stdout_path != NULL, stderr_path != NULL);
        dd_close_spawn_pipes(pipe_ends, 4);
        dd_free_wide_spawn(argv, argc, line, cwd, stdin_path, stdout_path, stderr_path);
        croak("unable to register GoRoutine child process handle");
    }
    /* The process handle stays in the registry until the child
       is collected (issue 595): only the thread handle goes. */
    CloseHandle(process.hThread);
    if (stdin_path || stdin_pipe) CloseHandle(child_in);
    if (stdout_path || stdout_pipe) CloseHandle(child_out);
    if (stderr_path && !same_redirect) CloseHandle(child_err);
    if (stdin_pipe) dd_pipe_register((UV)process.dwProcessId, DD_PIPE_STDIN, pipe_ends[0], pipe_names[0], 1);
    if (stdout_pipe) dd_pipe_register((UV)process.dwProcessId, DD_PIPE_STDOUT, pipe_ends[2], pipe_names[1], 1);
    dd_free_wide_spawn(argv, argc, line, cwd, stdin_path, stdout_path, stderr_path);
    return (UV)process.dwProcessId;
}
#else

/* One child pipe on POSIX, either direction (issue 272 part 1
   for stdin, issue 595 for stdout): both ends close-on-exec,
   so nothing but the file actions' dup can carry an end into a
   child, and the parent's end nonblocking, so a caller never
   waits on a full or an empty pipe. The child's end stays
   blocking, so its ordinary reads and prints work as they
   would on any pipe; its first nonblocking call is what
   changes it. Answers 1 with both ends standing, or 0 with
   nothing left open and the failure named in full in the
   caller's buffer, the caller being mid-spawn with the other
   pipe and the environment standing. */
static int dd_posix_child_pipe(const char *kind, int parent_index, int fds[2],
                               char *failure, size_t failure_size) {
    int flags;
    int i;
    fds[0] = -1;
    fds[1] = -1;
    if (pipe(fds) != 0) {
        snprintf(failure, failure_size,
                 "unable to create GoRoutine child %s pipe: %s", kind, strerror(errno));
        return 0;
    }
    /* Both ends must sit above descriptor 2 before the file
       actions are built: a parent whose own standard
       descriptors are closed can be handed 0, 1 or 2 by
       pipe(), and an end sitting on a standard descriptor
       would be closed by the actions' own addclose steps
       after the dup onto the child's standard stream. */
    for (i = 0; i < 2; i++) {
        if (fds[i] < 3) {
            int raised = fcntl(fds[i], F_DUPFD, 3);
            if (raised < 0) {
                snprintf(failure, failure_size,
                         "unable to raise GoRoutine child %s pipe descriptor: %s",
                         kind, strerror(errno));
                close(fds[0]); close(fds[1]);
                fds[0] = -1; fds[1] = -1;
                return 0;
            }
            close(fds[i]);
            fds[i] = raised;
        }
    }
    if (fcntl(fds[0], F_SETFD, FD_CLOEXEC) < 0
        || fcntl(fds[1], F_SETFD, FD_CLOEXEC) < 0) {
        snprintf(failure, failure_size,
                 "unable to set GoRoutine child %s pipe close-on-exec: %s",
                 kind, strerror(errno));
        close(fds[0]); close(fds[1]);
        fds[0] = -1; fds[1] = -1;
        return 0;
    }
    flags = fcntl(fds[parent_index], F_GETFL, 0);
    if (flags < 0 || fcntl(fds[parent_index], F_SETFL, flags | O_NONBLOCK) < 0) {
        snprintf(failure, failure_size,
                 "unable to set GoRoutine child %s pipe non-blocking: %s",
                 kind, strerror(errno));
        close(fds[0]); close(fds[1]);
        fds[0] = -1; fds[1] = -1;
        return 0;
    }
    return 1;
}

/* Every pipe descriptor this spawn still holds, closed and
   forgotten: a -1 is a pipe never made or an end already
   handed over. */
static void dd_close_spawn_pipe_fds(int fds[2]) {
    int i;
    for (i = 0; i < 2; i++) {
        if (fds[i] >= 0) close(fds[i]);
        fds[i] = -1;
    }
}

static UV dd_spawn_process(pTHX_ AV *argv_array, HV *options) {
    I32 argc = 0;
    char **argv = dd_argv_from_av(aTHX_ argv_array, &argc);
    const char *cwd = dd_option_text(aTHX_ options, "cwd");
    const char *stdout_path = dd_option_text(aTHX_ options, "stdout");
    const char *stderr_path = dd_option_text(aTHX_ options, "stderr");
    const char *stdin_path = dd_option_text(aTHX_ options, "stdin");
    int stdin_pipe = dd_option_flag(aTHX_ options, "stdin_pipe");
    int stdout_pipe = dd_option_flag(aTHX_ options, "stdout_pipe");
    char **child_env = dd_child_environment(aTHX_ options);
    posix_spawn_file_actions_t actions;
    posix_spawnattr_t attributes;
    posix_spawnattr_t *attributes_ptr = NULL;
    int attributes_initialized = 0;
    int process_group = 0;
    SV **group_slot = hv_fetch(options, "process_group", 13, 0);
    if (group_slot != NULL && SvOK(*group_slot)) process_group = SvTRUE(*group_slot) ? 1 : 0;
    /* The pipe shapes (issue 272 part 1, issue 595): a
       stdin_pipe child's stdin and a stdout_pipe child's
       stdout are pipes created here; the child's ends are
       duplicated onto its standard streams by the file
       actions, and the parent's ends - nonblocking and
       close-on-exec - are registered against the pid after a
       successful spawn, for write_stdin and close_stdin on
       the one and read_stdout and close_stdout on the other. */
    int pipe_fds[2] = { -1, -1 };
    int stdout_fds[2] = { -1, -1 };
    if (stdin_pipe || stdout_pipe) {
        char failure[256];
        if ((stdin_pipe && !dd_posix_child_pipe("stdin", 1, pipe_fds,
                                                failure, sizeof(failure)))
            || (stdout_pipe && !dd_posix_child_pipe("stdout", 0, stdout_fds,
                                                    failure, sizeof(failure)))) {
            dd_close_spawn_pipe_fds(pipe_fds);
            dd_close_spawn_pipe_fds(stdout_fds);
            dd_child_environment_free(child_env); free(argv);
            croak("%s", failure);
        }
    }
    int rc = posix_spawn_file_actions_init(&actions);
    if (rc != 0) { dd_close_spawn_pipe_fds(pipe_fds); dd_close_spawn_pipe_fds(stdout_fds); dd_child_environment_free(child_env); free(argv); croak("unable to initialise GoRoutine process actions: %s", strerror(rc)); }
    if (stdin_path) rc = posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, stdin_path, O_RDONLY, 0);
    if (rc == 0 && stdin_pipe) {
        rc = posix_spawn_file_actions_adddup2(&actions, pipe_fds[0], STDIN_FILENO);
        if (rc == 0) rc = posix_spawn_file_actions_addclose(&actions, pipe_fds[0]);
        if (rc == 0) rc = posix_spawn_file_actions_addclose(&actions, pipe_fds[1]);
    }
    if (rc == 0 && stdout_path) rc = posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, stdout_path, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (rc == 0 && stdout_pipe) {
        rc = posix_spawn_file_actions_adddup2(&actions, stdout_fds[1], STDOUT_FILENO);
        if (rc == 0) rc = posix_spawn_file_actions_addclose(&actions, stdout_fds[0]);
        if (rc == 0) rc = posix_spawn_file_actions_addclose(&actions, stdout_fds[1]);
    }
    if (rc == 0 && stderr_path) rc = posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, stderr_path, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (rc != 0) {
        dd_close_spawn_pipe_fds(pipe_fds); dd_close_spawn_pipe_fds(stdout_fds);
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
            dd_close_spawn_pipe_fds(pipe_fds); dd_close_spawn_pipe_fds(stdout_fds);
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
            dd_close_spawn_pipe_fds(pipe_fds); dd_close_spawn_pipe_fds(stdout_fds);
            posix_spawn_file_actions_destroy(&actions); dd_child_environment_free(child_env); free(argv);
            croak("unable to set GoRoutine child working directory: %s", strerror(rc));
        }
#else
        static char chdir_script[] = "cd \"$1\" || exit; shift; exec \"$@\"";
        wrapped_argv = (char **)calloc((size_t)argc + 5, sizeof(char *));
        if (wrapped_argv == NULL) {
            dd_close_spawn_pipe_fds(pipe_fds); dd_close_spawn_pipe_fds(stdout_fds);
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
        if (rc == 0) dd_pipe_register((UV)pid, DD_PIPE_STDIN, pipe_fds[1], NULL, 0);
        else close(pipe_fds[1]);
    }
    if (stdout_fds[0] >= 0) {
        /* The parent's copy of the child's write end closes here
           whatever happened: held open, it would keep the pipe
           from ever reaching end of file when the child exits. */
        close(stdout_fds[1]);
        if (rc == 0) dd_pipe_register((UV)pid, DD_PIPE_STDOUT, stdout_fds[0], NULL, 0);
        else close(stdout_fds[0]);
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

