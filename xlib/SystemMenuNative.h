#ifndef DD_SYSTEM_MENU_NATIVE_H
#define DD_SYSTEM_MENU_NATIVE_H

#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <errno.h>
#include <limits.h>
#include <string.h>
#include <stdlib.h>
#include <stdio.h>

#ifdef _WIN32
#  define WIN32_LEAN_AND_MEAN
#  include <windows.h>
#  include <wchar.h>
#else
#  include <sys/types.h>
#  include <sys/wait.h>
#  include <spawn.h>
#  include <unistd.h>
#  include <fcntl.h>
#  include <libgen.h>
#  include <dlfcn.h>
#  include <pthread.h>
extern char **environ;
#endif

#ifdef _WIN32
static HANDLE helper_process = NULL;
static HANDLE helper_write = NULL;
static HANDLE helper_read = NULL;
static SRWLOCK helper_lock = SRWLOCK_INIT;
#else
static int helper_fd = -1;
static int event_fd = -1;
static pid_t helper_pid = -1;
static pid_t pending_pid = -1;
static pthread_mutex_t helper_lock = PTHREAD_MUTEX_INITIALIZER;
#endif

#ifdef _WIN32
static void lock_helper(void) { AcquireSRWLockExclusive(&helper_lock); }
static void unlock_helper(void) { ReleaseSRWLockExclusive(&helper_lock); }
#else
static void lock_helper(void) { pthread_mutex_lock(&helper_lock); }
static void unlock_helper(void) { pthread_mutex_unlock(&helper_lock); }
#endif

#ifdef _WIN32
static void close_helper_state_unlocked(void)
{
    if (helper_write) { CloseHandle(helper_write); helper_write = NULL; }
    if (helper_read) { CloseHandle(helper_read); helper_read = NULL; }
    if (helper_process) { CloseHandle(helper_process); helper_process = NULL; }
}

static int helper_is_running_unlocked(void)
{
    DWORD rc;
    if (!helper_process) return 0;
    rc = WaitForSingleObject(helper_process, 0);
    if (rc == WAIT_TIMEOUT) return 1;
    close_helper_state_unlocked();
    return 0;
}

static int find_helper_path(wchar_t *out, size_t out_count)
{
    HMODULE mod = NULL;
    DWORD n;
    wchar_t *slash;
    const wchar_t *leaf = L"system_menu_helper.exe";

    if (!GetModuleHandleExW(
            GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
            GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
            (LPCWSTR)(const void *)&find_helper_path,
            &mod))
        return 0;

    n = GetModuleFileNameW(mod, out, (DWORD)out_count);
    if (!n || n >= out_count) return 0;

    slash = wcsrchr(out, L'\\');
    if (!slash) slash = wcsrchr(out, L'/');
    if (!slash) return 0;
    slash++;

    if ((size_t)(slash - out) + wcslen(leaf) + 1 > out_count)
        return 0;
    wcscpy(slash, leaf);

    return GetFileAttributesW(out) != INVALID_FILE_ATTRIBUTES;
}

static int write_all_win(HANDLE h, const char *buf, size_t len)
{
    while (len) {
        DWORD n = 0;
        DWORD want = len > 0x7fffffffU ? 0x7fffffffU : (DWORD)len;
        if (!WriteFile(h, buf, want, &n, NULL) || n == 0)
            return 0;
        buf += n;
        len -= n;
    }
    return 1;
}
/* Bounded handle inheritance for the menu helper (issue 593),
   the same rule the GoRoutine engine spawn follows, kept here
   in this header's own names because the menu XS builds against
   this header alone. CreateProcess with bInheritHandles TRUE
   and no handle list duplicates every inheritable handle in the
   parent into the helper, so a helper that outlives its parent
   keeps the parent's pipes open and a reader waiting on them
   never sees end of file. The helper is spawned through a
   STARTUPINFOEX whose PROC_THREAD_ATTRIBUTE_HANDLE_LIST
   (0x00020002) names exactly the de-duplicated standard
   handles in STARTUPINFO. There is no fallback: a list that
   cannot be built fails the spawn with the Windows error named.
   The system menu is macOS only as a product ruling, but this
   Windows helper still builds, and an unbounded spawn left in
   shipped code is the defect issue 593 exists to remove. */

/* Whether a handle is a console end. GetConsoleMode answers
   only a console, but it asks GENERIC_READ: a console handle
   held with lesser access, a write-only CONOUT$ installed as
   a standard handle above all, refuses it with
   ERROR_ACCESS_DENIED, where NUL, a file and a pipe refuse
   with ERROR_INVALID_HANDLE. That refusal counts only on a
   character device, so the file type never judges alone -
   NUL is FILE_TYPE_CHAR too, and stays what it is. The error
   is read before GetFileType can set one of its own. */
static int menu_is_console(HANDLE handle)
{
    DWORD console_mode = 0;
    DWORD error;
    if (GetConsoleMode(handle, &console_mode)) return 1;
    error = GetLastError();
    return error == ERROR_ACCESS_DENIED
        && GetFileType(handle) == FILE_TYPE_CHAR;
}

/* One standard handle made fit for the handle list, which may
   only contain inheritable handles: already inheritable as it
   stands, valid but not inheritable duplicated into a copy for
   this spawn only (the parent's own handle is never mutated,
   that being process-global state), and a missing or unusable
   standard handle - no console - replaced with NUL when
   allow_nul says it came from the parent's standard handles.
   A pipe this spawn opened itself must describe itself, never
   silently become NUL. A parent console handle takes NUL
   explicitly (issue 593, Ryan's ruling): console handles are
   not ordinary file or pipe handles and CreateProcess can
   refuse one named in a handle list, and the helper is created
   with CREATE_NO_WINDOW, with no console of its own to use one
   through. GetConsoleMode is the test, never the file type
   alone: NUL and other devices are FILE_TYPE_CHAR just as a
   console is, and only a console answers GetConsoleMode.
   That call asks GENERIC_READ, so a write-only console end -
   CONOUT$ opened GENERIC_WRITE and installed as a standard
   handle - refuses it with ERROR_ACCESS_DENIED; that one
   refusal, on a character device, is a console too. NUL,
   files and pipes refuse with ERROR_INVALID_HANDLE, so they
   are never taken for one. Only a parent
   standard handle is judged this way - allow_nul is what says
   so - so a pipe this spawn opened is never filtered. A copy
   or NUL handle is returned in *owned for the caller to close after the attempt. Returns
   the handle for STARTUPINFO, or NULL with *error set. */
static HANDLE menu_inheritable_handle(HANDLE original, DWORD access,
                                      int allow_nul, HANDLE *owned,
                                      DWORD *error)
{
    DWORD flags = 0;
    *owned = NULL;
    if (original != NULL && original != INVALID_HANDLE_VALUE) {
        if (allow_nul && menu_is_console(original)) {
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
        nul = CreateFileW(L"NUL", access,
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
   success; any other outcome, or an allocation, initialise or
   update failure, is the spawn's failure with nothing left
   allocated. The handles array must stay alive until
   CreateProcess has returned, and a list handed out is released
   with DeleteProcThreadAttributeList and free on both paths. */
static LPPROC_THREAD_ATTRIBUTE_LIST
menu_handle_attribute_list(HANDLE *handles, int count, DWORD *error)
{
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
#else
static void close_helper_state_unlocked(void)
{
    if (helper_fd >= 0) { close(helper_fd); helper_fd = -1; }
    if (event_fd >= 0) { close(event_fd); event_fd = -1; }
    helper_pid = -1;
}

static int helper_is_running_unlocked(void)
{
    int status;
    pid_t rc;
    if (helper_pid <= 0) return 0;
    rc = waitpid(helper_pid, &status, WNOHANG);
    if (rc == 0) return 1;
    if (rc == helper_pid || (rc < 0 && errno == ECHILD)) {
        close_helper_state_unlocked();
        return 0;
    }
    return 0;
}

static int find_helper_path(char *out, size_t out_size)
{
    Dl_info info;
    char bundle_path[PATH_MAX];
    char *dir;
    if (dladdr((void *)&find_helper_path, &info) == 0 || !info.dli_fname)
        return 0;
    if (strlen(info.dli_fname) >= sizeof(bundle_path)) return 0;
    strcpy(bundle_path, info.dli_fname);
    dir = dirname(bundle_path);
    if (snprintf(out, out_size, "%s/system_menu_helper", dir) >= (int)out_size)
        return 0;
    return access(out, X_OK) == 0;
}

static int write_all_posix(int fd, const char *buf, size_t len)
{
    while (len) {
        ssize_t n = write(fd, buf, len);
        if (n < 0) {
            if (errno == EINTR) continue;
            return 0;
        }
        buf += n;
        len -= (size_t)n;
    }
    return 1;
}
#endif

#endif
