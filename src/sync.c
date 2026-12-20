/*
 * sync.c: semaphores, resources and deadlock detection.
 */
#include <string.h>
#include "sync.h"
#include "kernel.h"

ksem_t     sems[MAX_SEMS];
int        nsems = 0;
resource_t resources[MAX_RES];
int        nres = 0;

/* Tick at which each process last blocked on a resource. For a deadlock, the
 * latest of these among the processes of one cycle is when the cycle closed. */
static tick_t res_blocked_at[MAX_PROCS + 1];

long long recover_released_instances = 0;
long      recover_discarded_cpu = 0;

ksem_t *sem_find(const char *name)
{
    for (int i = 0; i < nsems; i++) if (strcmp(sems[i].name, name) == 0) return &sems[i];
    return NULL;
}

ksem_t *sem_create(const char *name, int init)
{
    if (sem_find(name)) die("semaphore '%s' defined twice", name);
    if (nsems >= MAX_SEMS) die("too many semaphores");
    ksem_t *s = &sems[nsems++];
    strncpy(s->name, name, MAX_NAME - 1);
    s->value = init;
    q_init(&s->waiters);
    return s;
}

resource_t *res_find(const char *name)
{
    for (int i = 0; i < nres; i++) if (strcmp(resources[i].name, name) == 0) return &resources[i];
    return NULL;
}

resource_t *res_create(const char *name, int total)
{
    if (res_find(name)) die("resource '%s' defined twice", name);
    if (nres >= MAX_RES) die("too many resources");
    resource_t *r = &resources[nres++];
    memset(r, 0, sizeof(*r));
    strncpy(r->name, name, MAX_NAME - 1);
    r->total = r->available = total;
    q_init(&r->waiters);
    return r;
}

/* wait(S): if S > 0, take one and go on. Otherwise block in S's list. */
bool sync_wait(pcb_t *p, ksem_t *s)
{
    if (s->value > 0) {
        s->value--;
        trace("P%d wait(%s) -> %d", p->pid, s->name, s->value);
        return true;
    }
    trace("P%d wait(%s) blocks", p->pid, s->name);
    q_push(&s->waiters, p);
    proc_set_state(p, P_WAITING, W_SEM);
    return false;
}

/* signal(S): wake the first waiter, or S++ if nobody waits. */
void sync_signal(pcb_t *p, ksem_t *s)
{
    pcb_t *w = q_pop(&s->waiters);
    if (w) {
        trace("P%d signal(%s) wakes P%d", p->pid, s->name, w->pid);
        kernel_advance(w);                /* w goes past its `wait` op */
    } else {
        s->value++;
        trace("P%d signal(%s) -> %d", p->pid, s->name, s->value);
    }
}

bool res_acquire(pcb_t *p, resource_t *r, int n)
{
    if (n > r->total) die("P%d requests %d of '%s' but only %d exist", p->pid, n, r->name, r->total);
    if (r->available >= n && q_empty(&r->waiters)) {   /* no overtaking the waiters */
        r->available -= n;
        r->allocated[p->pid] += n;
        trace("P%d acquire(%s,%d) -> available %d", p->pid, r->name, n, r->available);
        return true;
    }
    r->requested[p->pid] = n;
    res_blocked_at[p->pid] = now;
    q_push(&r->waiters, p);
    proc_set_state(p, P_WAITING, W_RES);
    trace("P%d acquire(%s,%d) blocks (available %d)", p->pid, r->name, n, r->available);
    return false;
}

void res_release(pcb_t *p, resource_t *r, int n)
{
    if (r->allocated[p->pid] < n)
        die("P%d releases %d of '%s' but holds %d", p->pid, n, r->name, r->allocated[p->pid]);
    r->allocated[p->pid] -= n;
    r->available += n;
    trace("P%d release(%s,%d) -> available %d", p->pid, r->name, n, r->available);

    /* Give the instances to the waiters in FIFO order while they fit. */
    while (!q_empty(&r->waiters)) {
        pcb_t *w = q_peek(&r->waiters);
        int need = r->requested[w->pid];
        if (need > r->available) break;
        q_pop(&r->waiters);
        r->available -= need;
        r->allocated[w->pid] += need;
        r->requested[w->pid] = 0;
        trace("P%d granted %d of '%s'", w->pid, need, r->name);
        kernel_advance(w);
    }
}

/*
 * Deadlock detection (checkpoint 1), called every cfg.deadlock_interval ticks
 * (never if it is 0). Uses the detection algorithm of Sec. 8.6.2 (several
 * instances), with Available = r->available, Allocation = r->allocated and
 * Request = r->requested. Only resources are checked, not semaphores.
 * Deadlocked processes are printed as
 *     DEADLOCK t=<now> pids: 1 2
 * (pids from small to large, tests/run.sh looks for it), once per deadlocked
 * set.
 *
 * Deadlock recovery (Theme 8, see DESIGN.md). Without --recover the deadlock
 * is only reported and --max-ticks ends the run. With --recover least-cpu or
 * --recover most-held one victim of the deadlocked set is aborted with
 * kernel_abort(), which releases its allocations and wakes the waiters it
 * can. The set is then computed again, and another victim is chosen until
 * no deadlock is left. Every victim is printed as
 *     RECOVER t=<now> pid=<pid> name=<name> policy=<policy> released=<n>
 *             discarded_cpu=<n> cycle_closed=<t> delay=<now - t>
 * on one line. The cycle of the victim is the part of the deadlocked set that
 * is connected to it by "waits for a resource the other holds"; cycle_closed
 * is the latest tick at which one of its processes blocked, so delay is how
 * long the deadlock lasted before recovery broke it.
 */

/* Fill deadlocked[pid] with the result of the detection algorithm.
 * Returns the number of deadlocked processes. */
static int detect(bool deadlocked[])
{
    /* Work = currently available resources */
    int work[MAX_RES];

    /* Finish[pid] tells whether the process can finish */
    bool finish[MAX_PROCS + 1] = {false};

    for (int j = 0; j < nres; j++) {
        work[j] = resources[j].available;
    }

    /*
     * Processes holding no resources cannot be part
     * of a resource deadlock cycle.
     */
    for (int i = 0; i < nprocs; i++) {
        pcb_t *p = &procs[i];
        bool holds_any = false;

        for (int j = 0; j < nres; j++) {
            if (resources[j].allocated[p->pid] > 0) {
                holds_any = true;
            }
        }

        finish[p->pid] =
            (p->state == P_TERMINATED || !holds_any);
    }

    /*
     * Repeatedly find a process whose outstanding
     * requests can be satisfied by Work.
     */
    bool changed;

    do {
        changed = false;

        for (int i = 0; i < nprocs; i++) {
            pcb_t *p = &procs[i];
            int pid = p->pid;

            if (finish[pid]) {
                continue;
            }

            bool can_finish = true;

            for (int j = 0; j < nres; j++) {
                if (resources[j].requested[pid] > work[j]) {
                    can_finish = false;
                    break;
                }
            }

            if (!can_finish) {
                continue;
            }

            /*
             * Simulate completion and release
             * all allocated resources.
             */
            finish[pid] = true;
            changed = true;

            for (int j = 0; j < nres; j++) {
                work[j] += resources[j].allocated[pid];
            }
        }

    } while (changed);

    /* Any process still not finished is deadlocked. */
    int count = 0;

    for (int pid = 0; pid <= MAX_PROCS; pid++) {
        deadlocked[pid] = false;
    }

    for (int i = 0; i < nprocs; i++) {
        int pid = procs[i].pid;

        deadlocked[pid] = !finish[pid];

        if (deadlocked[pid]) {
            count++;
        }
    }

    return count;
}

/* Instances of every resource type that pid holds. long long, because the
 * sum over several large resources can pass INT_MAX. */
static long long held_instances(int pid)
{
    long long total = 0;

    for (int j = 0; j < nres; j++) {
        total += resources[j].allocated[pid];
    }

    return total;
}

/* How many times a process with this workload name was a victim in this run.
 * The same job can appear in several episodes, so ties go to the name that
 * was chosen less often. */
static char victim_names[MAX_PROCS][MAX_NAME];
static int  victim_counts[MAX_PROCS];
static int  nvictim_names = 0;

static int times_victim(const char *name)
{
    for (int k = 0; k < nvictim_names; k++) {
        if (strcmp(victim_names[k], name) == 0) {
            return victim_counts[k];
        }
    }

    return 0;
}

static void count_victim(const char *name)
{
    for (int k = 0; k < nvictim_names; k++) {
        if (strcmp(victim_names[k], name) == 0) {
            victim_counts[k]++;
            return;
        }
    }

    if (nvictim_names < MAX_PROCS) {
        snprintf(victim_names[nvictim_names], MAX_NAME, "%s", name);
        victim_counts[nvictim_names] = 1;
        nvictim_names++;
    }
}

/* True if p waits for a resource that q holds. */
static bool waits_for(int p, int q)
{
    for (int j = 0; j < nres; j++) {
        if (resources[j].requested[p] > 0 && resources[j].allocated[q] > 0) {
            return true;
        }
    }

    return false;
}

/* The tick at which the cycle of v closed: the latest block among the
 * deadlocked processes connected to v by waits_for, in either direction. */
static tick_t cycle_closed_at(const bool deadlocked[], int v)
{
    bool in_cycle[MAX_PROCS + 1] = {false};
    int  stack[MAX_PROCS + 1];
    int  top = 0;
    tick_t closed = res_blocked_at[v];

    in_cycle[v] = true;
    stack[top++] = v;

    while (top > 0) {
        int p = stack[--top];

        for (int i = 0; i < nprocs; i++) {
            int q = procs[i].pid;

            if (!deadlocked[q] || in_cycle[q]) {
                continue;
            }

            if (waits_for(p, q) || waits_for(q, p)) {
                in_cycle[q] = true;
                stack[top++] = q;

                if (res_blocked_at[q] > closed) {
                    closed = res_blocked_at[q];
                }
            }
        }
    }

    return closed;
}

/*
 * Choose the victim among the deadlocked processes.
 *   least-cpu: the fewest CPU ticks used so far (least work discarded)
 *   most-held: the most allocated instances over all resource types
 *              (frees the most for the others)
 * Ties: the name chosen fewer times before, then the lower pid.
 */
static pcb_t *choose_victim(const bool deadlocked[])
{
    bool most_held = strcmp(cfg.recover_name, "most-held") == 0;
    pcb_t *best = NULL;
    long long best_score = 0;

    for (int i = 0; i < nprocs; i++) {
        pcb_t *p = &procs[i];

        if (!deadlocked[p->pid]) {
            continue;
        }

        /* Larger score is better, so least-cpu uses minus the CPU time. */
        long long score = most_held ? held_instances(p->pid) : -(long long)p->cpu_time;

        if (best == NULL || score > best_score) {
            best = p;
            best_score = score;
            continue;
        }

        if (score < best_score) {
            continue;
        }

        int tp = times_victim(p->name), tb = times_victim(best->name);

        if (tp < tb || (tp == tb && p->pid < best->pid)) {
            best = p;
        }
    }

    return best;
}

void deadlock_check(void)
{
    /* Remember previously reported deadlocks */
    static bool previously_reported[MAX_PROCS + 1];

    bool deadlocked[MAX_PROCS + 1];
    int count = detect(deadlocked);

    /* Report only when the deadlocked set changes. */
    bool different = false;

    for (int pid = 1; pid <= MAX_PROCS; pid++) {
        if (deadlocked[pid] != previously_reported[pid]) {
            different = true;
        }
    }

    if (count > 0 && different) {
        printf("DEADLOCK t=%ld pids:", now);

        for (int pid = 1; pid <= MAX_PROCS; pid++) {
            if (deadlocked[pid]) {
                printf(" %d", pid);
            }
        }

        printf("\n");
    }

    /* Recovery: abort one victim at a time until no deadlock is left. */
    while (cfg.recover_name && count > 0) {
        pcb_t *v = choose_victim(deadlocked);
        long discarded = v->cpu_time;
        long long released = held_instances(v->pid);
        tick_t closed = cycle_closed_at(deadlocked, v->pid);

        printf("RECOVER t=%ld pid=%d name=%s policy=%s released=%lld discarded_cpu=%ld "
               "cycle_closed=%ld delay=%ld\n",
               now, v->pid, v->name, cfg.recover_name, released, discarded,
               closed, now - closed);
        recover_released_instances += released;
        recover_discarded_cpu += discarded;
        count_victim(v->name);
        kernel_abort(v);   /* releases its allocations and wakes waiters */

        count = detect(deadlocked);
    }

    /* Store current deadlock state for future checks */
    for (int pid = 1; pid <= MAX_PROCS; pid++) {
        previously_reported[pid] = deadlocked[pid];
    }
}
