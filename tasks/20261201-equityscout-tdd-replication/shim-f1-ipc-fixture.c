/*
 * shim-f1-ipc-fixture: test harness for the SHIM-F1 / PG-LOCAL-RECLAIM unit. NOT shipped tooling - it exists to
 * prove, against the live shim table, (a) that the OLD shim re-issues an id a USED entry already holds,
 * (b) that the FIXED shim never does, and (c) that pg-shm-reap refuses to unlink an id claimed by more than one
 * used entry. Run it with LD_PRELOAD=$ROOT/shim.so so shmget/shmctl resolve to the shim under test.
 *
 *   list                      read the shim table; report entries, slots-used and dup-id-groups
 *   create <keybase> <n>     shmget+shmat n tiny segments, print the id the shim handed out for each
 *   drop <id>                shmctl(id, IPC_RMID) - the shim's own removal path
 *   inject <keyA> <keyB> <id>  hand-write TWO used entries that claim the SAME id (plus seg.<id>): the F1 state
 *                              the fixed allocator cannot produce, so it must be injected to be tested
 *   clear-key <key>          clear every used entry carrying <key> (fixture tidying only, never unlinks)
 *
 * Direct table writes mirror the shim's layout (struct entry / struct meta / META_SIZE) and are taken under the
 * same flock the shim uses.
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/file.h>
#include <sys/ipc.h>
#include <sys/shm.h>

#define SHIM_DIR "/tmp/sysvshm"
#define META_PATH "/tmp/sysvshm/.meta"
#define MAXIPC 64
#define META_SIZE 4096
#define FIX_KEYBASE_LIMIT 900000000L   /* fixture keys stay far from anything Postgres records */

struct entry { int key; int id; unsigned size; short natt; short used; };
struct meta { int next_shm_id; int next_sem_id; struct entry shm[MAXIPC]; struct entry sem[MAXIPC]; };

static int holders(struct meta *m, int id) {
    int n = 0;
    for (int i = 0; i < MAXIPC; i++) if (m->shm[i].used && m->shm[i].id == id) n++;
    return n;
}

/* Map .meta RW. Returns the meta pointer and the fd through *fdp, or NULL. Caller closes/unmaps.
   Creation mirrors the shim's own meta(): O_CREAT, then the file is grown to META_SIZE so the mirror maps. */
static struct meta *open_table(int *fdp) {
    mkdir(SHIM_DIR, 0777);                 /* same first step as the shim's own meta() */
    int fd = open(META_PATH, O_RDWR | O_CREAT, 0666);
    if (fd < 0) { fprintf(stderr, "FIXTURE NOTABLE %s: %s\n", META_PATH, strerror(errno)); return NULL; }
    struct stat st;
    if (fstat(fd, &st) == 0 && st.st_size < META_SIZE && ftruncate(fd, META_SIZE) != 0) {
        fprintf(stderr, "FIXTURE FTRUNCATE %s: %s\n", META_PATH, strerror(errno));
        close(fd);
        return NULL;
    }
    void *map = mmap(NULL, META_SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (map == MAP_FAILED) {
        fprintf(stderr, "FIXTURE MAPFAIL %s: %s\n", META_PATH, strerror(errno));
        close(fd);
        return NULL;
    }
    *fdp = fd;
    return (struct meta *) map;
}

static int mode_list(void) {
    int fd; struct meta *m = open_table(&fd);
    if (!m) return 12;
    if (flock(fd, LOCK_EX) != 0) { fprintf(stderr, "FIXTURE FLOCKFAIL %s\n", strerror(errno)); close(fd); return 13; }
    int used = 0, dup_groups = 0, dup_entries = 0;
    for (int i = 0; i < MAXIPC; i++) {
        if (!m->shm[i].used) continue;
        used++;
        printf("ENTRY key=%d id=%d natt=%d size=%u\n", m->shm[i].key, m->shm[i].id, (int) m->shm[i].natt, m->shm[i].size);
    }
    for (int id = 1; id <= 4096; id++) {
        int h = holders(m, id);
        if (h > 1) { dup_groups++; dup_entries += h; }
    }
    printf("LIST entries=%d slots-used=%d dup-id-groups=%d dup-id-entries=%d next_shm_id=%d\n",
           used, used, dup_groups, dup_entries, m->next_shm_id);
    flock(fd, LOCK_UN);
    close(fd);
    return dup_groups > 0 ? 3 : 0;   /* rc 3 = the table contains a duplicate id */
}

static int mode_create(long keybase, int n) {
    int dup = 0;
    int fd; struct meta *before = open_table(&fd);
    if (!before) return 12;
    for (int i = 0; i < n; i++) {
        long key = keybase + i;
        int id = shmget((key_t) key, 4096, IPC_CREAT | 0666);
        if (id < 0) { printf("CREATE-FAIL key=%ld errno=%d (%s)\n", key, errno, strerror(errno)); continue; }
        void *p = shmat(id, NULL, 0);
        if (p == (void *) -1) printf("CREATE key=%ld id=%d SHMATFAIL=%s\n", key, id, strerror(errno));
        else printf("CREATE key=%ld id=%d\n", key, id);
        /* Was this id already claimed by another used entry at the moment it was handed out? */
        if (before != NULL && holders(before, id) > 1) { printf("DUPLICATE-ID id=%d held-by=%d\n", id, holders(before, id)); dup++; }
    }
    if (before != NULL) { munmap(before, META_SIZE); close(fd); }
    return dup > 0 ? 3 : 0;
}

static int mode_drop(int id) {
    if (shmctl(id, IPC_RMID, NULL) != 0) {
        printf("DROP-FAIL id=%d errno=%d (%s)\n", id, errno, strerror(errno));
        return 1;
    }
    printf("DROP id=%d\n", id);
    return 0;
}

static int mode_inject(long key_a, long key_b, int id) {
    int fd; struct meta *m = open_table(&fd);
    if (!m) return 12;
    if (flock(fd, LOCK_EX) != 0) { fprintf(stderr, "FIXTURE FLOCKFAIL %s\n", strerror(errno)); close(fd); return 13; }
    int placed = 0;
    long keys[2] = { key_a, key_b };
    for (int k = 0; k < 2 && placed < 2; k++) {
        for (int i = 0; i < MAXIPC; i++) {
            if (m->shm[i].used) continue;
            m->shm[i].key = (int) keys[k];
            m->shm[i].id = id;
            m->shm[i].size = 4096;
            m->shm[i].natt = 0;
            m->shm[i].used = 1;
            printf("INJECT key=%ld id=%d slot=%d\n", keys[k], id, i);
            placed++;
            break;
        }
    }
    flock(fd, LOCK_UN);
    char path[256];
    snprintf(path, sizeof path, "%s/seg.%d", SHIM_DIR, id);
    int sfd = open(path, O_RDWR | O_CREAT | O_TRUNC, 0666);
    if (sfd >= 0) { if (ftruncate(sfd, 4096) != 0) fprintf(stderr, "FIXTURE FTRUNCATE %s: %s\n", path, strerror(errno)); close(sfd); }
    else fprintf(stderr, "FIXTURE SEGCREATE %s: %s\n", path, strerror(errno));
    close(fd);
    return placed == 2 ? 0 : 1;
}

static int mode_clear_key(long key) {
    int fd; struct meta *m = open_table(&fd);
    if (!m) return 12;
    if (flock(fd, LOCK_EX) != 0) { fprintf(stderr, "FIXTURE FLOCKFAIL %s\n", strerror(errno)); close(fd); return 13; }
    int cleared = 0;
    for (int i = 0; i < MAXIPC; i++)
        if (m->shm[i].used && (long) m->shm[i].key == key) { memset(&m->shm[i], 0, sizeof m->shm[i]); cleared++; }
    flock(fd, LOCK_UN);
    close(fd);
    printf("CLEAR-KEY key=%ld cleared=%d\n", key, cleared);
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: ipc-fixture list | create <keybase> <n> | drop <id> | inject <keyA> <keyB> <id> | clear-key <key>\n");
        return 2;
    }
    if (strcmp(argv[1], "list") == 0) return mode_list();
    if (strcmp(argv[1], "create") == 0 && argc == 4) return mode_create(strtol(argv[2], NULL, 10), atoi(argv[3]));
    if (strcmp(argv[1], "drop") == 0 && argc == 3) return mode_drop(atoi(argv[2]));
    if (strcmp(argv[1], "inject") == 0 && argc == 5)
        return mode_inject(strtol(argv[2], NULL, 10), strtol(argv[3], NULL, 10), atoi(argv[4]));
    if (strcmp(argv[1], "clear-key") == 0 && argc == 3) return mode_clear_key(strtol(argv[2], NULL, 10));
    fprintf(stderr, "usage: ipc-fixture list | create <keybase> <n> | drop <id> | inject <keyA> <keyB> <id> | clear-key <key>\n");
    return 2;
}
