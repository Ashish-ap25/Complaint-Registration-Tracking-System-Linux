/* ====================================================================
 * shm_stats.c  -  Live complaint statistics in System V SHARED MEMORY
 *                 protected by a System V SEMAPHORE
 * (Week 13: synchronization & locking, Week 14: shared memory IPC)
 *
 *   shm_stats update <total> <open> <inprog> <resolved> <closed> <rejected>
 *   shm_stats show
 *   shm_stats remove
 * ==================================================================== */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <libgen.h>
#include <limits.h>
#include <sys/ipc.h>
#include <sys/shm.h>
#include <sys/sem.h>

struct crts_stats {
    int    total, open, inprog, resolved, closed, rejected;
    long   updates;          /* how many times the segment was written */
    pid_t  last_pid;         /* process that wrote last               */
    time_t last_time;
};

union semun { int val; struct semid_ds *buf; unsigned short *array; };

/* key is derived from the project's data directory with ftok() */
static key_t make_key(int id) {
    char exe[PATH_MAX], path[PATH_MAX];
    ssize_t n = readlink("/proc/self/exe", exe, sizeof(exe) - 1);
    if (n < 0) { perror("readlink"); exit(1); }
    exe[n] = '\0';
    snprintf(path, sizeof(path), "%s/../data", dirname(exe));
    key_t k = ftok(path, id);
    if (k == -1) { perror("ftok (run setup.sh first)"); exit(1); }
    return k;
}

static void sem_op(int semid, int delta) {          /* P = -1, V = +1 */
    struct sembuf op = { 0, (short)delta, SEM_UNDO };
    if (semop(semid, &op, 1) == -1) { perror("semop"); exit(1); }
}

int main(int argc, char *argv[]) {
    if (argc < 2) {
        fprintf(stderr, "Usage: %s update t o i r c j | show | remove\n", argv[0]);
        return 1;
    }

    int created = 0;
    int shmid = shmget(make_key('S'), sizeof(struct crts_stats), 0660 | IPC_CREAT);
    if (shmid == -1) { perror("shmget"); return 1; }

    int semid = semget(make_key('M'), 1, 0660 | IPC_CREAT | IPC_EXCL);
    if (semid != -1) {                       /* first user initialises it to 1 (unlocked) */
        union semun arg = { .val = 1 };
        semctl(semid, 0, SETVAL, arg);
        created = 1;
    } else {
        semid = semget(make_key('M'), 1, 0660);
        if (semid == -1) { perror("semget"); return 1; }
    }

    if (strcmp(argv[1], "remove") == 0) {
        shmctl(shmid, IPC_RMID, NULL);
        semctl(semid, 0, IPC_RMID);
        printf("Shared memory and semaphore removed.\n");
        return 0;
    }

    struct crts_stats *s = shmat(shmid, NULL, 0);
    if (s == (void *)-1) { perror("shmat"); return 1; }
    if (created) memset(s, 0, sizeof(*s));

    if (strcmp(argv[1], "update") == 0 && argc == 8) {
        sem_op(semid, -1);                   /* ---- enter critical section ---- */
        s->total    = atoi(argv[2]);
        s->open     = atoi(argv[3]);
        s->inprog   = atoi(argv[4]);
        s->resolved = atoi(argv[5]);
        s->closed   = atoi(argv[6]);
        s->rejected = atoi(argv[7]);
        s->updates++;
        s->last_pid  = getpid();
        s->last_time = time(NULL);
        sem_op(semid, +1);                   /* ---- leave critical section ---- */
        printf("updated\n");
    } else if (strcmp(argv[1], "show") == 0) {
        struct crts_stats copy;
        sem_op(semid, -1);
        copy = *s;                           /* take a consistent snapshot */
        sem_op(semid, +1);
        char when[64] = "never";
        if (copy.last_time)
            strftime(when, sizeof(when), "%d-%m-%Y %H:%M:%S", localtime(&copy.last_time));
        printf("+------------------------------------------+\n");
        printf("|   CRTS LIVE STATISTICS (shared memory)   |\n");
        printf("+------------------------------------------+\n");
        printf("| Total complaints      : %6d           |\n", copy.total);
        printf("| Open                  : %6d           |\n", copy.open);
        printf("| In-Progress           : %6d           |\n", copy.inprog);
        printf("| Resolved              : %6d           |\n", copy.resolved);
        printf("| Closed                : %6d           |\n", copy.closed);
        printf("| Rejected              : %6d           |\n", copy.rejected);
        printf("+------------------------------------------+\n");
        printf(" shmid=%d semid=%d  writes=%ld\n", shmid, semid, copy.updates);
        printf(" last written by PID %d at %s\n", (int)copy.last_pid, when);
    } else {
        fprintf(stderr, "Bad arguments\n");
        shmdt(s);
        return 1;
    }
    shmdt(s);
    return 0;
}
