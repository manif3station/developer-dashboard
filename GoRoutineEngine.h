/* GoRoutineEngine.h - the GoRoutine engine core (R592/R643).
 *
 * The engine lives in C under the Perl API, as the module already
 * does: the XS access layer is C, and this header carries the
 * engine's own machinery - the named channel registry with its
 * queues, the dynamic slot logic and close state, and the engine's
 * own threading for running Perl callbacks in parallel.
 *
 * Threading here is the engine's own: native operating system
 * threads created and joined inside the XS layer, each carrying a
 * Perl interpreter the engine clones and owns through the C API.
 * No Perl-level threads machinery is used anywhere: no Perl code
 * loads a threads module, creates a thread, or shares a variable.
 * The exported Perl surface stays go, channel, choose, waitgroup,
 * wait_all and context.
 *
 * Values cross between interpreters as frozen byte strings (the
 * Perl layer freezes on send and thaws on receive with Storable),
 * so the registry itself only ever holds bytes and never touches
 * an SV owned by another interpreter.
 *
 * Single translation unit only, like GoRoutineEvent.h: this header
 * defines static globals and functions and is included exactly
 * once, from HtmlEscape.xs.
 */
#ifndef GOROUTINE_ENGINE_H
#define GOROUTINE_ENGINE_H

#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#  include <windows.h>
   typedef CRITICAL_SECTION eng_mutex_t;
   typedef CONDITION_VARIABLE eng_cond_t;
   typedef HANDLE eng_thread_t;
#  define ENG_MUTEX_INIT(m)   InitializeCriticalSection(m)
#  define ENG_MUTEX_LOCK(m)   EnterCriticalSection(m)
#  define ENG_MUTEX_UNLOCK(m) LeaveCriticalSection(m)
#  define ENG_COND_INIT(c)    InitializeConditionVariable(c)
#  define ENG_COND_WAIT(c, m) SleepConditionVariableCS((c), (m), INFINITE)
#  define ENG_COND_SIGNAL(c)  WakeConditionVariable(c)
#  define ENG_COND_BCAST(c)   WakeAllConditionVariable(c)
#else
#  include <pthread.h>
   typedef pthread_mutex_t eng_mutex_t;
   typedef pthread_cond_t eng_cond_t;
   typedef pthread_t eng_thread_t;
#  define ENG_MUTEX_INIT(m)   pthread_mutex_init((m), NULL)
#  define ENG_MUTEX_LOCK(m)   pthread_mutex_lock(m)
#  define ENG_MUTEX_UNLOCK(m) pthread_mutex_unlock(m)
#  define ENG_COND_INIT(c)    pthread_cond_init((c), NULL)
#  define ENG_COND_WAIT(c, m) pthread_cond_wait((c), (m))
#  define ENG_COND_SIGNAL(c)  pthread_cond_signal(c)
#  define ENG_COND_BCAST(c)   pthread_cond_broadcast(c)
#endif

/* ---- channel registry ------------------------------------------- */

typedef struct eng_blob {
    char            *data;
    size_t           len;
    struct eng_blob *next;
} eng_blob_t;

typedef struct eng_chan {
    char             *name;
    long              slot;      /* queue capacity; 0 = rendezvous */
    int               closed;
    unsigned long     gen;       /* bumped on every state change */
    long              qlen;
    eng_blob_t       *head;
    eng_blob_t       *tail;
    long              waiting_receivers;
    long              waiting_senders;
    eng_mutex_t       mutex;
    eng_cond_t        cond;
    struct eng_chan  *next;
} eng_chan_t;

static eng_chan_t *eng_channels = NULL;
static eng_mutex_t eng_registry_mutex;
static int         eng_registry_ready = 0;

static void eng_ensure_registry(pTHX)
{
    if (!eng_registry_ready) {
        ENG_MUTEX_INIT(&eng_registry_mutex);
        eng_registry_ready = 1;
    }
}

/* Find the channel for a name, creating it on first use. The
 * returned channel is NOT locked; callers lock its own mutex. */
static eng_chan_t *eng_chan_find(pTHX_ const char *name)
{
    eng_chan_t *ch;
    eng_ensure_registry(aTHX);
    ENG_MUTEX_LOCK(&eng_registry_mutex);
    for (ch = eng_channels; ch; ch = ch->next) {
        if (strcmp(ch->name, name) == 0) {
            ENG_MUTEX_UNLOCK(&eng_registry_mutex);
            return ch;
        }
    }
    ch = (eng_chan_t *)calloc(1, sizeof(eng_chan_t));
    if (!ch) {
        ENG_MUTEX_UNLOCK(&eng_registry_mutex);
        return NULL;
    }
    ch->name = strdup(name);
    ch->slot = 0;
    ENG_MUTEX_INIT(&ch->mutex);
    ENG_COND_INIT(&ch->cond);
    ch->next = eng_channels;
    eng_channels = ch;
    ENG_MUTEX_UNLOCK(&eng_registry_mutex);
    return ch;
}

/* Result codes for the channel operations. The XS layer turns the
 * negative ones into deaths in the calling interpreter, so an error
 * is raised on the thread that made the call. */
#define ENG_OK            0
#define ENG_CLOSED_SEND  -1   /* send attempted on a closed channel */
#define ENG_ALREADY      -2   /* close attempted on a closed channel */
#define ENG_NOMEM        -3

/* eng_chan_send: queue one frozen value, waiting while the queue
 * is at the slot bound. With a zero slot the send waits until a
 * receiver is waiting, then hands over through the queue head. */
static int eng_chan_send(pTHX_ const char *name, const char *data, size_t len)
{
    eng_chan_t *ch = eng_chan_find(aTHX, name);
    eng_blob_t *blob;
    if (!ch) return ENG_NOMEM;
    blob = (eng_blob_t *)malloc(sizeof(eng_blob_t));
    if (!blob) return ENG_NOMEM;
    blob->data = (char *)malloc(len ? len : 1);
    if (!blob->data) { free(blob); return ENG_NOMEM; }
    memcpy(blob->data, data, len);
    blob->len = len;
    blob->next = NULL;

    ENG_MUTEX_LOCK(&ch->mutex);
    for (;;) {
        if (ch->closed) {
            ENG_MUTEX_UNLOCK(&ch->mutex);
            free(blob->data);
            free(blob);
            return ENG_CLOSED_SEND;
        }
        if (ch->qlen < ch->slot
            || (ch->qlen == 0 && ch->waiting_receivers > 0)) {
            if (ch->tail) ch->tail->next = blob; else ch->head = blob;
            ch->tail = blob;
            ch->qlen++;
            ch->gen++;
            ENG_COND_BCAST(&ch->cond);
            ENG_MUTEX_UNLOCK(&ch->mutex);
            return ENG_OK;
        }
        ch->waiting_senders++;
        ENG_COND_WAIT(&ch->cond, &ch->mutex);
        ch->waiting_senders--;
    }
}

/* eng_chan_receive: take the head value, waiting while the queue
 * is empty and the channel is open. On a closed, drained channel
 * returns ENG_OK with *out_data NULL (the Perl layer reads that as
 * undef). The caller frees *out_data. */
static int eng_chan_receive(pTHX_ const char *name, char **out_data, size_t *out_len)
{
    eng_chan_t *ch = eng_chan_find(aTHX, name);
    if (!ch) return ENG_NOMEM;
    ENG_MUTEX_LOCK(&ch->mutex);
    for (;;) {
        if (ch->qlen > 0) {
            eng_blob_t *blob = ch->head;
            ch->head = blob->next;
            if (!ch->head) ch->tail = NULL;
            ch->qlen--;
            ch->gen++;
            *out_data = blob->data;
            *out_len = blob->len;
            free(blob);
            ENG_COND_BCAST(&ch->cond);
            ENG_MUTEX_UNLOCK(&ch->mutex);
            return ENG_OK;
        }
        if (ch->closed) {
            *out_data = NULL;
            *out_len = 0;
            ENG_MUTEX_UNLOCK(&ch->mutex);
            return ENG_OK;
        }
        ch->waiting_receivers++;
        /* A waiting receiver can release a rendezvous sender. */
        ENG_COND_BCAST(&ch->cond);
        ENG_COND_WAIT(&ch->cond, &ch->mutex);
        ch->waiting_receivers--;
    }
}

/* eng_chan_slot: set the dynamic queue size. Wakes every waiter so
 * blocked senders re-check against the new number at once. */
static int eng_chan_slot(pTHX_ const char *name, long slot)
{
    eng_chan_t *ch = eng_chan_find(aTHX, name);
    if (!ch) return ENG_NOMEM;
    ENG_MUTEX_LOCK(&ch->mutex);
    ch->slot = slot;
    ch->gen++;
    ENG_COND_BCAST(&ch->cond);
    ENG_MUTEX_UNLOCK(&ch->mutex);
    return ENG_OK;
}

/* eng_chan_close: close the channel and wake every waiter.
 * Receivers drain what is queued and then take the undef rule;
 * senders waiting or arriving later take ENG_CLOSED_SEND. */
static int eng_chan_close(pTHX_ const char *name)
{
    eng_chan_t *ch = eng_chan_find(aTHX, name);
    if (!ch) return ENG_NOMEM;
    ENG_MUTEX_LOCK(&ch->mutex);
    if (ch->closed) {
        ENG_MUTEX_UNLOCK(&ch->mutex);
        return ENG_ALREADY;
    }
    ch->closed = 1;
    ch->gen++;
    ENG_COND_BCAST(&ch->cond);
    ENG_MUTEX_UNLOCK(&ch->mutex);
    return ENG_OK;
}

/* eng_chan_snapshot: read the state choose() reasons about, under
 * the channel's own lock: queue length, closed flag, generation,
 * and how many receivers and senders are waiting. */
static void eng_chan_snapshot(pTHX_ const char *name,
                              long *qlen, int *closed,
                              unsigned long *gen,
                              long *waiting_receivers,
                              long *waiting_senders,
                              long *slot)
{
    eng_chan_t *ch = eng_chan_find(aTHX, name);
    if (!ch) {
        *qlen = 0; *closed = 0; *gen = 0;
        *waiting_receivers = 0; *waiting_senders = 0; *slot = 0;
        return;
    }
    ENG_MUTEX_LOCK(&ch->mutex);
    *qlen = ch->qlen;
    *closed = ch->closed;
    *gen = ch->gen;
    *waiting_receivers = ch->waiting_receivers;
    *waiting_senders = ch->waiting_senders;
    *slot = ch->slot;
    ENG_MUTEX_UNLOCK(&ch->mutex);
}

/* eng_chan_wait_change: wait until the channel's generation moves
 * past the given value or the timeout (milliseconds) passes.
 * Returns 1 when the generation changed, 0 on timeout. Choose uses
 * this to sleep across several channels in turn without burning
 * CPU; the wait is short and re-checks every case each round. */
static int eng_chan_wait_change(pTHX_ const char *name,
                                unsigned long gen, long timeout_ms)
{
    eng_chan_t *ch = eng_chan_find(aTHX, name);
    int changed;
    if (!ch) return 0;
    ENG_MUTEX_LOCK(&ch->mutex);
    if (ch->gen == gen && timeout_ms > 0) {
#ifdef _WIN32
        SleepConditionVariableCS(&ch->cond, &ch->mutex, (DWORD)timeout_ms);
#else
        struct timespec ts;
        clock_gettime(CLOCK_REALTIME, &ts);
        ts.tv_sec += timeout_ms / 1000;
        ts.tv_nsec += (timeout_ms % 1000) * 1000000L;
        if (ts.tv_nsec >= 1000000000L) { ts.tv_sec++; ts.tv_nsec -= 1000000000L; }
        pthread_cond_timedwait(&ch->cond, &ch->mutex, &ts);
#endif
    }
    changed = (ch->gen != gen) ? 1 : 0;
    ENG_MUTEX_UNLOCK(&ch->mutex);
    return changed;
}

/* eng_chan_try_send / eng_chan_try_receive: the non-blocking
 * forms choose() fires with. ENG_WOULD_BLOCK (-4) means the
 * operation cannot complete right now; a try-receive on a closed,
 * drained channel succeeds with *out_data NULL, as receive does. */
#define ENG_WOULD_BLOCK  -4

static int eng_chan_try_send(pTHX_ const char *name, const char *data, size_t len)
{
    eng_chan_t *ch = eng_chan_find(aTHX, name);
    eng_blob_t *blob;
    if (!ch) return ENG_NOMEM;
    ENG_MUTEX_LOCK(&ch->mutex);
    if (ch->closed) {
        ENG_MUTEX_UNLOCK(&ch->mutex);
        return ENG_CLOSED_SEND;
    }
    if (!(ch->qlen < ch->slot
          || (ch->qlen == 0 && ch->waiting_receivers > 0))) {
        ENG_MUTEX_UNLOCK(&ch->mutex);
        return ENG_WOULD_BLOCK;
    }
    blob = (eng_blob_t *)malloc(sizeof(eng_blob_t));
    if (!blob) { ENG_MUTEX_UNLOCK(&ch->mutex); return ENG_NOMEM; }
    blob->data = (char *)malloc(len ? len : 1);
    if (!blob->data) { free(blob); ENG_MUTEX_UNLOCK(&ch->mutex); return ENG_NOMEM; }
    memcpy(blob->data, data, len);
    blob->len = len;
    blob->next = NULL;
    if (ch->tail) ch->tail->next = blob; else ch->head = blob;
    ch->tail = blob;
    ch->qlen++;
    ch->gen++;
    ENG_COND_BCAST(&ch->cond);
    ENG_MUTEX_UNLOCK(&ch->mutex);
    return ENG_OK;
}

static int eng_chan_try_receive(pTHX_ const char *name, char **out_data, size_t *out_len)
{
    eng_chan_t *ch = eng_chan_find(aTHX, name);
    if (!ch) return ENG_NOMEM;
    ENG_MUTEX_LOCK(&ch->mutex);
    if (ch->qlen > 0) {
        eng_blob_t *blob = ch->head;
        ch->head = blob->next;
        if (!ch->head) ch->tail = NULL;
        ch->qlen--;
        ch->gen++;
        *out_data = blob->data;
        *out_len = blob->len;
        free(blob);
        ENG_COND_BCAST(&ch->cond);
        ENG_MUTEX_UNLOCK(&ch->mutex);
        return ENG_OK;
    }
    if (ch->closed) {
        *out_data = NULL;
        *out_len = 0;
        ENG_MUTEX_UNLOCK(&ch->mutex);
        return ENG_OK;
    }
    ENG_MUTEX_UNLOCK(&ch->mutex);
    return ENG_WOULD_BLOCK;
}

/* eng_chan_recv_waiter: adjust a channel's waiting-receiver
 * count without blocking. While choose() waits it stands as a
 * waiting receiver on each of its receive-case channels, so a
 * rendezvous sender can hand its value into the queue and wake
 * the choose, exactly as it would for a blocked receive. */
static void eng_chan_recv_waiter(pTHX_ const char *name, long delta)
{
    eng_chan_t *ch = eng_chan_find(aTHX, name);
    if (!ch) return;
    ENG_MUTEX_LOCK(&ch->mutex);
    ch->waiting_receivers += delta;
    if (ch->waiting_receivers < 0) ch->waiting_receivers = 0;
    ch->gen++;
    ENG_COND_BCAST(&ch->cond);
    ENG_MUTEX_UNLOCK(&ch->mutex);
}

/* ---- waitgroup registry ------------------------------------------ *
 * Named counters in the WaitGroup shape: add and done move the
 * counter, wait blocks while it is above zero. The counter lives
 * in C for the same reason the channels do: routines on engine
 * threads mark done from their own interpreters. */

typedef struct eng_wg {
    char           *name;
    long            count;
    eng_mutex_t     mutex;
    eng_cond_t      cond;
    struct eng_wg  *next;
} eng_wg_t;

static eng_wg_t *eng_waitgroups = NULL;

#define ENG_NEGATIVE  -5

static eng_wg_t *eng_wg_find(pTHX_ const char *name)
{
    eng_wg_t *wg;
    eng_ensure_registry(aTHX);
    ENG_MUTEX_LOCK(&eng_registry_mutex);
    for (wg = eng_waitgroups; wg; wg = wg->next) {
        if (strcmp(wg->name, name) == 0) {
            ENG_MUTEX_UNLOCK(&eng_registry_mutex);
            return wg;
        }
    }
    wg = (eng_wg_t *)calloc(1, sizeof(eng_wg_t));
    if (!wg) {
        ENG_MUTEX_UNLOCK(&eng_registry_mutex);
        return NULL;
    }
    wg->name = strdup(name);
    wg->count = 0;
    ENG_MUTEX_INIT(&wg->mutex);
    ENG_COND_INIT(&wg->cond);
    wg->next = eng_waitgroups;
    eng_waitgroups = wg;
    ENG_MUTEX_UNLOCK(&eng_registry_mutex);
    return wg;
}

/* eng_wg_add: move the counter by delta. A move that would take
 * it below zero is refused whole (the counter is unchanged) and
 * reported as ENG_NEGATIVE, so the caller dies at its own site. */
static int eng_wg_add(pTHX_ const char *name, long delta, long *new_count)
{
    eng_wg_t *wg = eng_wg_find(aTHX, name);
    if (!wg) return ENG_NOMEM;
    ENG_MUTEX_LOCK(&wg->mutex);
    if (wg->count + delta < 0) {
        *new_count = wg->count;
        ENG_MUTEX_UNLOCK(&wg->mutex);
        return ENG_NEGATIVE;
    }
    wg->count += delta;
    *new_count = wg->count;
    if (wg->count == 0) ENG_COND_BCAST(&wg->cond);
    ENG_MUTEX_UNLOCK(&wg->mutex);
    return ENG_OK;
}

/* eng_wg_wait: block while the counter is above zero. */
static int eng_wg_wait(pTHX_ const char *name)
{
    eng_wg_t *wg = eng_wg_find(aTHX, name);
    if (!wg) return ENG_NOMEM;
    ENG_MUTEX_LOCK(&wg->mutex);
    while (wg->count > 0) {
        ENG_COND_WAIT(&wg->cond, &wg->mutex);
    }
    ENG_MUTEX_UNLOCK(&wg->mutex);
    return ENG_OK;
}

/* ---- engine threads ---------------------------------------------- *
 * Each finite routine runs on an engine thread carrying a cloned
 * interpreter. The callback is handed over through a package scalar:
 * the spawning interpreter stores the code reference in
 * $Developer::Dashboard::GoRoutine::_ENG_CB under the registry lock,
 * clones, and the worker reads its own clone of that scalar. */

typedef struct eng_routine {
    eng_thread_t          thread;
    PerlInterpreter      *interp;
    int                   joined;
    struct eng_routine   *next;
} eng_routine_t;

static eng_routine_t   *eng_routines = NULL;
static PerlInterpreter *eng_main_interp = NULL;

#ifdef _WIN32
static DWORD WINAPI eng_worker_entry(void *arg)
#else
static void *eng_worker_entry(void *arg)
#endif
{
    PerlInterpreter *interp = (PerlInterpreter *)arg;
    PERL_SET_CONTEXT(interp);
    {
        dTHXa(interp);
        SV *cb = get_sv("Developer::Dashboard::GoRoutine::_ENG_CB", 0);
        SV *worker_flag = get_sv("Developer::Dashboard::GoRoutine::_ENG_WORKER", GV_ADD);
        sv_setiv(worker_flag, 1);
        /* A worker never runs END blocks: they belong to the main
         * interpreter's shutdown, and the module's END drain would
         * pump the clone's copied routine table. */
        PL_exit_flags &= ~PERL_EXIT_DESTRUCT_END;
        /* The clone inherits a copy of the parent's jump
         * environment stack, whose buffers belong to the parent
         * thread's frames. Give this thread its own environment
         * for everything it does - the callback call and the
         * interpreter teardown alike - so a death or a destructor
         * on this thread can only ever land here. */
        {
            dJMPENV;
            int jmp_ret = 0;
            JMPENV_PUSH(jmp_ret);
            if (jmp_ret == 0) {
                dSP;
                ENTER;
                SAVETMPS;
                PUSHMARK(SP);
                XPUSHs(cb ? cb : &PL_sv_undef);
                PUTBACK;
                call_pv("Developer::Dashboard::GoRoutine::_ev_invoke_callback",
                        G_DISCARD | G_EVAL);
                FREETMPS;
                LEAVE;
                perl_destruct(interp);
            }
            JMPENV_POP;
        }
        perl_free(interp);
    }
#ifdef _WIN32
    return 0;
#else
    return NULL;
#endif
}

/* eng_go: clone the calling interpreter and run the callback on a
 * new engine thread. Returns 0 on success, -1 when this perl has
 * no interpreter threads. The callback SV is taken from the package
 * scalar the XS caller has just set (see _eng_go in the XS). */
static int eng_go(pTHX)
{
#ifdef USE_ITHREADS
    PerlInterpreter *me = aTHX;
    PerlInterpreter *clone;
    eng_routine_t *rec;
    eng_ensure_registry(aTHX);
    if (!eng_main_interp) eng_main_interp = aTHX;
    ENG_MUTEX_LOCK(&eng_registry_mutex);
    clone = perl_clone(me, CLONEf_KEEP_PTR_TABLE | CLONEf_CLONE_HOST);
    /* This perl's perl_clone leaves the calling context pointing
     * at the clone; restore the caller's interpreter explicitly,
     * or every later call in this thread runs against the clone's
     * stacks. */
    PERL_SET_CONTEXT(me);
    rec = (eng_routine_t *)malloc(sizeof(eng_routine_t));
    if (!rec) {
        ENG_MUTEX_UNLOCK(&eng_registry_mutex);
        return -1;
    }
    rec->interp = clone;
    rec->joined = 0;
#ifdef _WIN32
    rec->thread = CreateThread(NULL, 0, eng_worker_entry, clone, 0, NULL);
#else
    pthread_create(&rec->thread, NULL, eng_worker_entry, clone);
#endif
    rec->next = eng_routines;
    eng_routines = rec;
    ENG_MUTEX_UNLOCK(&eng_registry_mutex);
    return 0;
#else
    return -1;
#endif
}

/* eng_join_all: join every engine thread not yet joined. Called
 * from the main interpreter only; a worker asking to join would
 * deadlock on itself, so from any other interpreter it returns at
 * once. Returns the number of threads joined by this call. */
static long eng_join_all(pTHX)
{
    eng_routine_t *rec;
    long joined = 0;
    if (!eng_main_interp || aTHX != eng_main_interp) return 0;
    ENG_MUTEX_LOCK(&eng_registry_mutex);
    rec = eng_routines;
    ENG_MUTEX_UNLOCK(&eng_registry_mutex);
    for (; rec; rec = rec->next) {
        if (!rec->joined) {
#ifdef _WIN32
            WaitForSingleObject(rec->thread, INFINITE);
            CloseHandle(rec->thread);
#else
            pthread_join(rec->thread, NULL);
#endif
            rec->joined = 1;
            joined++;
        }
    }
    return joined;
}

/* eng_running: how many engine threads are still unjoined. */
static long eng_running(pTHX)
{
    eng_routine_t *rec;
    long n = 0;
    if (!eng_main_interp || aTHX != eng_main_interp) return 0;
    for (rec = eng_routines; rec; rec = rec->next) {
        if (!rec->joined) n++;
    }
    return n;
}

#endif /* GOROUTINE_ENGINE_H */
