MODULE = Developer::Dashboard    PACKAGE = Developer::Dashboard::GoRoutine

PROTOTYPES: ENABLE

UV
spawn(argv_array, options)
    AV *argv_array
    HV *options
  CODE:
    RETVAL = dd_spawn_process(aTHX_ argv_array, options);
  OUTPUT:
    RETVAL

SV *
write_stdin(pid, bytes)
    UV pid
    SV *bytes
  CODE:
    {
        STRLEN len = 0;
        const char *data = SvPVbyte(bytes, len);
        /* The entry is acquired for the whole write: its
           reference count holds the pipe end open, so a
           concurrent close_stdin cannot close the descriptor -
           or let its number be reused - under this write. */
        dd_pipe_entry *entry = dd_pipe_acquire(pid, DD_PIPE_STDIN);
        if (entry == NULL) {
            SETERRNO(EBADF, EBADF);
            RETVAL = &PL_sv_undef;
        }
#ifdef _WIN32
        else if (len > 0x7fffffff) {
            dd_pipe_release(entry);
            SETERRNO(EINVAL, EINVAL);
            RETVAL = &PL_sv_undef;
        }
        else {
            HANDLE end = entry->end;
            HANDLE event = CreateEvent(NULL, TRUE, FALSE, NULL);
            if (event == NULL) {
                dd_pipe_release(entry);
                SETERRNO(EIO, EIO);
                RETVAL = &PL_sv_undef;
            }
            else {
                OVERLAPPED overlapped;
                ZeroMemory(&overlapped, sizeof(overlapped));
                overlapped.hEvent = event;
                /* The byte count travels in a real variable,
                   never NULL: a write that completes
                   synchronously reports its count through
                   WriteFile's own out parameter, while a
                   count read back through
                   GetOverlappedResult without waiting can
                   call that finished write incomplete and
                   throw its bytes away down the EIO path.
                   The overlapped read below stays for the
                   path that went pending. */
                DWORD transferred = 0;
                /* One call moves at most one pipe capacity
                   (issue 595): a frame past the 64 KiB buffer
                   is the caller's loop over short counts, so no
                   single overlapped write stands pending over
                   bytes the pipe cannot hold whole and comes
                   back cancelled with nothing settled. */
                if (len > DD_PIPE_READ_CAPACITY) len = DD_PIPE_READ_CAPACITY;
                BOOL ok = WriteFile(end, data, (DWORD)len, &transferred, &overlapped);
                int synchronous = ok ? 1 : 0;
                DWORD error = ok ? ERROR_SUCCESS : GetLastError();
                int report_eagain = 0;
                DWORD settled = 0;
                if (!ok && error == ERROR_IO_PENDING) {
                    DWORD wait_result = WaitForSingleObject(event, 0);
                    if (wait_result == WAIT_OBJECT_0) {
                        ok = TRUE;
                    }
                    else {
                        /* WAIT_TIMEOUT: the pipe is full and
                           the child is not reading.
                           WAIT_FAILED or any other outcome:
                           the wait itself failed, so the
                           write's state is unknown. Either
                           way the operation is cancelled and
                           settled, and the settled count is
                           kept: bytes transferred before the
                           cancel are already the child's,
                           and reporting would-block over
                           them would make the caller resend
                           them and deliver them twice. A
                           failed wait never folds into the
                           success path - only the settle's
                           own count is believed. */
                        CancelIoEx(end, &overlapped);
                        GetOverlappedResult(end, &overlapped, &settled, TRUE);
                        report_eagain = 1;
                    }
                }
                if (report_eagain) {
                    CloseHandle(event);
                    dd_pipe_release(entry);
                    /* A settled count above zero is a
                       successful partial write, the POSIX
                       shape: the caller advances by it and
                       retries only the remainder. Would-
                       block is reported only when nothing
                       was transferred. */
                    if (settled > 0) RETVAL = newSViv((IV)settled);
                    else {
                        SETERRNO(EAGAIN, EAGAIN);
                        RETVAL = &PL_sv_undef;
                    }
                }
                else {
                    DWORD count = synchronous ? transferred : 0;
                    /* A pending write that completed during
                       the zero wait is read back with the
                       wait flag set: its event is already
                       signalled, so the read cannot block,
                       and the write can no longer be
                       discarded as ERROR_IO_INCOMPLETE on a
                       technicality when it succeeded. */
                    if (ok && !synchronous) ok = GetOverlappedResult(end, &overlapped, &count, TRUE);
                    error = ok ? ERROR_SUCCESS : GetLastError();
                    CloseHandle(event);
                    dd_pipe_release(entry);
                    if (ok && count == 0 && len > 0) {
                        /* A completed write that moved nothing
                           is would-block, exactly as the settled
                           path above rules: the synchronous
                           completion on a full pipe settles with
                           a zero count, and a nonzero write must
                           never come back as a defined zero, or
                           the caller reads a full pipe as a
                           successful write of nothing. */
                        SETERRNO(EAGAIN, EAGAIN);
                        RETVAL = &PL_sv_undef;
                    }
                    else if (ok) RETVAL = newSViv((IV)count);
                    else if (error == ERROR_BROKEN_PIPE || error == ERROR_NO_DATA) {
                        SETERRNO(EPIPE, EPIPE);
                        RETVAL = &PL_sv_undef;
                    }
                    else {
                        SETERRNO(EIO, EIO);
                        RETVAL = &PL_sv_undef;
                    }
                }
            }
        }
#else
        else {
            /* The one nonblocking write both directions share:
               SIGPIPE held off for its duration, a short count
               for a short write, errno named for the rest. */
            int error = 0;
            long written = dd_pipe_write_once(entry->end, data, (size_t)len, &error);
            dd_pipe_release(entry);
            if (written < 0) {
                SETERRNO(error, error);
                RETVAL = &PL_sv_undef;
            }
            else RETVAL = newSViv((IV)written);
        }
#endif
    }
  OUTPUT:
    RETVAL

int
close_stdin(pid)
    UV pid
  CODE:
    RETVAL = dd_pipe_close(pid, DD_PIPE_STDIN) ? 1 : 0;
  OUTPUT:
    RETVAL

SV *
read_stdout(pid)
    UV pid
  CODE:
    {
        /* The entry is acquired for the whole read, exactly as
           write_stdin acquires its own: the reference count
           holds the pipe end open, so a concurrent close_stdout
           cannot close the descriptor - or let its number be
           reused - under this read. The answer is the bytes
           standing ready, up to one pipe capacity, the empty
           string at end of file once the child has closed its
           stdout and the pipe is drained, and undef with $!
           set otherwise: EAGAIN when nothing stands ready, so
           the call never waits, EBADF when the pid has no open
           stdout pipe. End of file keeps answering the empty
           string until close_stdout, as a drained filehandle
           would. */
        dd_pipe_entry *entry = dd_pipe_acquire(pid, DD_PIPE_STDOUT);
        if (entry == NULL) {
            SETERRNO(EBADF, EBADF);
            RETVAL = &PL_sv_undef;
        }
        else {
            SV *bytes = newSV(DD_PIPE_READ_CAPACITY + 1);
            int error = 0;
            long count = dd_pipe_read_once(entry->end, SvPVX(bytes),
                                           DD_PIPE_READ_CAPACITY, &error);
            dd_pipe_release(entry);
            if (count < 0) {
                SvREFCNT_dec(bytes);
                SETERRNO(error, error);
                RETVAL = &PL_sv_undef;
            }
            else {
                SvCUR_set(bytes, (STRLEN)count);
                SvPOK_on(bytes);
                *SvEND(bytes) = '\0';
                RETVAL = bytes;
            }
        }
    }
  OUTPUT:
    RETVAL

int
close_stdout(pid)
    UV pid
  CODE:
    RETVAL = dd_pipe_close(pid, DD_PIPE_STDOUT) ? 1 : 0;
  OUTPUT:
    RETVAL

SV *
read_own_stdin()
  CODE:
    {
        /* The child's half of a stdin_pipe conversation
           (issue 595): this process's own stdin, read raw and
           nonblocking, with the same three answers as
           read_stdout - the bytes standing ready, the empty
           string at end of input, undef with $!{EAGAIN} when
           nothing stands ready. Raw is the point: Perl's
           buffered STDIN would hold bytes where a poll loop
           cannot see them, and on Windows a buffered read of a
           pipe waits. The two must not be mixed on one stdin:
           bytes Perl has already buffered are not in the pipe
           for this call to find. */
        SV *bytes = newSV(DD_PIPE_READ_CAPACITY + 1);
        int error = 0;
        long count;
#ifdef _WIN32
        HANDLE end = GetStdHandle(STD_INPUT_HANDLE);
        if (end == NULL || end == INVALID_HANDLE_VALUE) {
            count = -1;
            error = EBADF;
        }
        else count = dd_pipe_read_once(end, SvPVX(bytes),
                                       DD_PIPE_READ_CAPACITY, &error);
#else
        if (!dd_own_descriptor_nonblocking(STDIN_FILENO, &error)) count = -1;
        else count = dd_pipe_read_once(STDIN_FILENO, SvPVX(bytes),
                                       DD_PIPE_READ_CAPACITY, &error);
#endif
        if (count < 0) {
            SvREFCNT_dec(bytes);
            SETERRNO(error, error);
            RETVAL = &PL_sv_undef;
        }
        else {
            SvCUR_set(bytes, (STRLEN)count);
            SvPOK_on(bytes);
            *SvEND(bytes) = '\0';
            RETVAL = bytes;
        }
    }
  OUTPUT:
    RETVAL

SV *
write_own_stdout(bytes)
    SV *bytes
  CODE:
    {
        /* The child's half of a stdout_pipe conversation
           (issue 595): this process's own stdout, written raw
           and nonblocking, with write_stdin's answers - the
           count moved, which may be short, undef with
           $!{EAGAIN} when the pipe is full and $!{EPIPE} when
           the parent has closed its end or gone, never a
           signal and never a wait. The first call puts the
           stdout into nonblocking mode for good, so buffered
           prints must not be mixed into it afterwards: a print
           can then move part of a line and drop the rest where
           nobody is told. */
        STRLEN len = 0;
        const char *data = SvPVbyte(bytes, len);
        int error = 0;
        long written;
#ifdef _WIN32
        HANDLE end = GetStdHandle(STD_OUTPUT_HANDLE);
        if (end == NULL || end == INVALID_HANDLE_VALUE) {
            written = -1;
            error = EBADF;
        }
        else written = dd_pipe_write_once(end, data, (size_t)len, &error);
#else
        if (!dd_own_descriptor_nonblocking(STDOUT_FILENO, &error)) written = -1;
        else written = dd_pipe_write_once(STDOUT_FILENO, data, (size_t)len, &error);
#endif
        if (written < 0) {
            SETERRNO(error, error);
            RETVAL = &PL_sv_undef;
        }
        else RETVAL = newSViv((IV)written);
    }
  OUTPUT:
    RETVAL

int
close_job(pid)
    UV pid
  CODE:
#ifdef _WIN32
    RETVAL = dd_job_close(pid) ? 1 : 0;
#else
    RETVAL = 0;
#endif
  OUTPUT:
    RETVAL

SV *
pipe_security_report(pid)
    UV pid
  CODE:
    /* The pipe-security seam (issue 595): for each live child
       pipe this process spawned for the pid, the real random
       name it was created under, the security descriptor read
       back from the operating system for the held handle as
       SDDL (GetSecurityInfo on that handle, never a string
       the creation intended), and whether the creation
       carried PIPE_REJECT_REMOTE_CLIENTS - the one field no
       Windows call reads back, so it is the creation record.
       The entry is acquired for the read, so a concurrent
       close cannot close the handle under it. Undef where no
       live pipe stands for the pid, and off Windows, where a
       pipe has no name and no descriptor. A descriptor the
       kernel will not read back croaks loud rather than
       answering a report with the security left out. */
#ifdef _WIN32
    {
        HV *report = newHV();
        const char *kinds[2] = { "stdin", "stdout" };
        int found = 0;
        int kind;
        for (kind = 0; kind < 2; kind++) {
            dd_pipe_entry *entry = dd_pipe_acquire(pid, kind);
            DWORD error = ERROR_SUCCESS;
            char *sddl;
            HV *end;
            if (entry == NULL) continue;
            sddl = dd_pipe_sddl(entry->end, &error);
            if (sddl == NULL) {
                dd_pipe_release(entry);
                SvREFCNT_dec((SV *)report);
                croak("unable to read back GoRoutine child %s pipe security (Windows error %lu)",
                      kinds[kind], (unsigned long)error);
            }
            end = newHV();
            (void)hv_store(end, "name", 4,
                           newSVpv(entry->name ? entry->name : "", 0), 0);
            (void)hv_store(end, "sddl", 4, newSVpv(sddl, 0), 0);
            (void)hv_store(end, "reject_remote_clients", 21,
                           newSViv(entry->reject_remote_clients ? 1 : 0), 0);
            LocalFree(sddl);
            dd_pipe_release(entry);
            (void)hv_store(report, kinds[kind],
                           (I32)strlen(kinds[kind]),
                           newRV_noinc((SV *)end), 0);
            found++;
        }
        if (found == 0) {
            SvREFCNT_dec((SV *)report);
            RETVAL = &PL_sv_undef;
        }
        else RETVAL = newRV_noinc((SV *)report);
    }
#else
    PERL_UNUSED_ARG(pid);
    RETVAL = &PL_sv_undef;
#endif
  OUTPUT:
    RETVAL

void
subreaper_syscall()
  PPCODE:
    /* The Linux child-subreaper call (issue 313 D2), as the two
       numbers a spawned wrapper process needs to make the call
       itself through perl's syscall(): the prctl syscall
       number for the build architecture and the
       PR_SET_CHILD_SUBREAPER constant (36 on every Linux
       architecture). The flag can only be set by the process
       that is to hold it, and posix_spawn offers no pre-exec
       hook, so the numbers travel to the one place that can
       make the call - the spawned process's own first step.
       Off Linux the list is empty and no call is made. */
#if defined(__linux__) && defined(SYS_prctl)
    EXTEND(SP, 2);
    PUSHs(sv_2mortal(newSViv((IV)SYS_prctl)));
    PUSHs(sv_2mortal(newSViv((IV)36)));
#endif

int
process_running(pid)
    UV pid
  CODE:
#ifdef _WIN32
    {
        if (pid == 0) RETVAL = 0;
        else {
            /* A held child is judged on its held handle alone
               (issue 595); only a pid this process never
               spawned is opened by number. */
            int held = 0;
            HANDLE process = dd_held_process_handle(pid, &held);
            if (held && process == NULL)
                croak("unable to inspect held GoRoutine child process");
            if (!held) process = OpenProcess(SYNCHRONIZE, FALSE, (DWORD)pid);
            if (process == NULL) {
                DWORD error = GetLastError();
                if (error == ERROR_ACCESS_DENIED) RETVAL = 1;
                else if (error == ERROR_INVALID_PARAMETER) RETVAL = 0;
                else RETVAL = 0;
            }
            else {
                DWORD result = WaitForSingleObject(process, 0);
                CloseHandle(process);
                if (result == WAIT_FAILED)
                    croak("unable to inspect GoRoutine child process (Windows error %lu)",
                          (unsigned long)GetLastError());
                RETVAL = result == WAIT_TIMEOUT ? 1 : 0;
            }
        }
    }
#else
    if (pid == 0 || pid > (UV)INT_MAX) RETVAL = 0;
    else if (kill((pid_t)pid, 0) == 0 || errno == EPERM) RETVAL = 1;
    else if (errno == ESRCH) RETVAL = 0;
    else croak("unable to inspect GoRoutine child process: %s", strerror(errno));
#endif
  OUTPUT:
    RETVAL

int
process_exited(pid)
    UV pid
  CODE:
    if (pid == 0)
        croak("invalid GoRoutine child process identifier");
#ifdef _WIN32
    if (pid > (UV)0xFFFFFFFFUL)
        croak("invalid GoRoutine child process identifier");
    {
        int held = 0;
        HANDLE process = dd_held_process_handle(pid, &held);
        if (held && process == NULL)
            croak("unable to inspect held GoRoutine child process");
        if (!held) process = OpenProcess(SYNCHRONIZE, FALSE, (DWORD)pid);
        if (process == NULL) {
            DWORD error = GetLastError();
            if (error == ERROR_INVALID_PARAMETER) RETVAL = 1;
            else croak("unable to inspect GoRoutine child process (Windows error %lu)",
                       (unsigned long)error);
        }
        else {
            DWORD result = WaitForSingleObject(process, 0);
            DWORD error = result == WAIT_FAILED ? GetLastError() : ERROR_SUCCESS;
            CloseHandle(process);
            if (result == WAIT_FAILED)
                croak("unable to inspect GoRoutine child process (Windows error %lu)",
                      (unsigned long)error);
            RETVAL = result == WAIT_OBJECT_0 ? 1 : 0;
        }
    }
#else
    {
        siginfo_t info;
        int result;
        if (pid == 0 || pid > (UV)INT_MAX)
            croak("invalid GoRoutine child process identifier");
        memset(&info, 0, sizeof(info));
        do { result = waitid(P_PID, (id_t)pid, &info, WEXITED | WNOHANG | WNOWAIT); }
        while (result < 0 && errno == EINTR);
        if (result < 0 && errno == ECHILD) {
            if (kill((pid_t)pid, 0) == 0 || errno == EPERM) RETVAL = 0;
            else if (errno == ESRCH) RETVAL = 1;
            else croak("unable to inspect GoRoutine process: %s", strerror(errno));
        }
        else if (result < 0)
            croak("unable to inspect GoRoutine child process: %s", strerror(errno));
        else RETVAL = info.si_pid != 0 ? 1 : 0;
    }
#endif
  OUTPUT:
    RETVAL

int
wait_process(pid)
    UV pid
  CODE:
    if (pid == 0)
        croak("invalid GoRoutine child process identifier");
#ifdef _WIN32
    {
        if (pid > (UV)0xFFFFFFFFUL)
            croak("invalid GoRoutine child process identifier");
        int held = 0;
        HANDLE process = dd_held_process_handle(pid, &held);
        if (held && process == NULL)
            croak("unable to wait for held GoRoutine child process");
        if (!held)
            process = OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION,
                                  FALSE, (DWORD)pid);
        DWORD wait_result, exit_code = 0;
        if (process == NULL) {
            DWORD error = GetLastError();
            if (error == ERROR_INVALID_PARAMETER) {
                /* No held entry and no process object to open: a
                   child already collected, or never this
                   process's. Treat the child as exited.
                   No exit code survives to report, so return the
                   unknown-status code the POSIX branch uses when the wait
                   status cannot be determined. */
                RETVAL = 255;
            }
            else
                croak("unable to open GoRoutine child process (Windows error %lu)",
                      (unsigned long)error);
        }
        else {
            wait_result = WaitForSingleObject(process, INFINITE);
            if (wait_result != WAIT_OBJECT_0 || !GetExitCodeProcess(process, &exit_code)) {
                DWORD error = GetLastError();
                CloseHandle(process);
                croak("unable to wait for GoRoutine child process (Windows error %lu)",
                      (unsigned long)error);
            }
            CloseHandle(process);
            /* The leader is reaped: its Job Object registration
               (issue 313 D2) goes with it, and closing the job
               handle ends any member still standing under
               KILL_ON_JOB_CLOSE. */
            dd_job_close(pid);
            RETVAL = (int)exit_code;
        }
    }
#else
    {
        int status = 0;
        pid_t result;
        if (pid == 0 || pid > (UV)INT_MAX)
            croak("invalid GoRoutine child process identifier");
        do { result = waitpid((pid_t)pid, &status, 0); } while (result < 0 && errno == EINTR);
        if (result < 0 && errno == ECHILD) {
            /* The child has already been reaped - by another waiter in
               this process, or by the kernel under a SIGCHLD disposition
               that reaps children automatically - so no exit code
               survives to report. Answer the 255 unknown status, the
               same answer the Windows branch gives for a child whose
               process object is already gone, instead of throwing an
               error the caller cannot act on. */
            RETVAL = 255;
        }
        else if (result < 0)
            croak("unable to wait for GoRoutine child process: %s", strerror(errno));
        else if (WIFEXITED(status)) RETVAL = WEXITSTATUS(status);
        else if (WIFSIGNALED(status)) RETVAL = 128 + WTERMSIG(status);
        else RETVAL = 255;
    }
#endif
  OUTPUT:
    RETVAL

int
terminate_process(pid, signal_name="TERM")
    UV pid
    const char *signal_name
  CODE:
#ifdef _WIN32
    {
        DWORD code;
        if (strEQ(signal_name, "KILL")) code = 137;
        else if (strEQ(signal_name, "TERM")) code = 143;
        else croak("unsupported GoRoutine termination signal '%s'", signal_name);
        /* The pid is bounded before anything is terminated, the
           same invalid-identifier answer the POSIX branch gives
           for pid 0 and for a pid past its pid_t range, and the
           same DWORD bound process_exited and wait_process carry
           on this platform. Without it a pid above the DWORD
           range - a negative caller pid arrives here as a huge
           UV, and an oversized one keeps its high bits - would
           truncate in the (DWORD) cast below and terminate
           whatever unrelated process holds the low bits, while
           pid 0 would fail the open and come back as a silent
           zero instead of the documented exception. The check
           stands ahead of the job lookup too, so an invalid
           identifier is one exception whichever path the pid
           would have taken. */
        if (pid == 0 || pid > (UV)0xFFFFFFFFUL)
            croak("invalid GoRoutine child process identifier");
        /* A held child is terminated over its job's whole
           membership where a job stands (issue 313 D2: the
           tree is the unit, including any member that left
           the process group), else over the held process
           handle itself (issue 595) - and a held pid never
           falls through to OpenProcess, whatever the call
           answered, because the bare number is the reuse
           road. Only a pid this process never spawned keeps
           the standing open-by-number road. */
        {
            int held_result = dd_job_terminate(pid, code);
            if (held_result >= 0) RETVAL = held_result;
            else {
            HANDLE process = OpenProcess(PROCESS_TERMINATE, FALSE, (DWORD)pid);
            if (process == NULL) RETVAL = 0;
            else {
                RETVAL = TerminateProcess(process, code) ? 1 : 0;
                CloseHandle(process);
            }
            }
        }
    }
#else
    {
        int signal_number;
        if (strEQ(signal_name, "TERM")) signal_number = SIGTERM;
        else if (strEQ(signal_name, "KILL")) signal_number = SIGKILL;
        else if (strEQ(signal_name, "HUP")) signal_number = SIGHUP;
        else if (strEQ(signal_name, "INT")) signal_number = SIGINT;
        else croak("unsupported GoRoutine termination signal '%s'", signal_name);
        if (pid == 0 || pid > (UV)INT_MAX)
            croak("invalid GoRoutine child process identifier");
        RETVAL = kill((pid_t)pid, signal_number) == 0 ? 1 : 0;
        if (!RETVAL && errno != ESRCH)
            croak("unable to terminate GoRoutine child process: %s", strerror(errno));
    }
#endif
  OUTPUT:
    RETVAL

SV *
process_table()
  CODE:
    /* The native termination primitives (issue 325 Stage 2):
       the process-table read and parse, the descendants walk,
       the validate-and-signal step and the capability report,
       as data-returning entry points. The Perl layer reaches
       this one by its fully-qualified name at the point of
       use, so a test can stand the table down by redefining
       it. */
    RETVAL = dd_proc_table_sv(aTHX);
  OUTPUT:
    RETVAL

SV *
process_row(pid)
    UV pid
  CODE:
    /* The per-pid companion to the table read: one process's
       row from the native per-pid read, reached by its
       fully-qualified name at the point of use, as the table
       read is, so a test can stand it down the same way. */
    RETVAL = dd_proc_row_sv(aTHX_ pid);
  OUTPUT:
    RETVAL

SV *
descendants_of(rows, root)
    AV *rows
    UV root
  CODE:
    RETVAL = dd_descendants_sv(aTHX_ rows, root);
  OUTPUT:
    RETVAL

SV *
validate_and_signal(pid, token, signum)
    UV pid
    const char *token
    IV signum
  CODE:
    RETVAL = dd_validate_and_signal_sv(aTHX_ pid, token, signum);
  OUTPUT:
    RETVAL

SV *
process_table_capabilities()
  CODE:
    RETVAL = dd_capabilities_sv(aTHX);
  OUTPUT:
    RETVAL

IV
process_session(pid)
    UV pid
  CODE:
    /* Issue 552: one process's session id through getsid(2).
       Darwin ps reports a masked session pointer, never the
       numeric id, so a session census cannot read it there;
       the syscall is the one true source on every POSIX host.
       Windows has no sessions and answers 0. */
#ifdef _WIN32
    RETVAL = 0;
#else
    {
        pid_t sid = getsid((pid_t)pid);
        RETVAL = sid > 0 ? (IV)sid : 0;
    }
#endif
  OUTPUT:
    RETVAL
