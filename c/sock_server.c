/* ====================================================================
 * sock_server.c  -  TCP server for remote complaint registration
 * (Week 15: socket programming for client-server communication,
 *  Week 12: fork(), exec(), wait(), signals)
 *
 *   sock_server [port]          default port 5050
 *
 * Protocol (one line per connection):
 *   ADD|login|name|category|priority|description
 *   STATUS|CMP-2026-0001
 *   STATS
 * ==================================================================== */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <signal.h>
#include <errno.h>
#include <libgen.h>
#include <limits.h>
#include <time.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <sys/wait.h>

#define BUF 1024
static char crts_path[PATH_MAX];
static volatile sig_atomic_t running = 1;

static void on_child(int sig) {          /* reap finished children (no zombies) */
    (void)sig;
    int saved = errno;
    while (waitpid(-1, NULL, WNOHANG) > 0) ;
    errno = saved;
}
static void on_stop(int sig) { (void)sig; running = 0; }

static void log_line(const char *ip, const char *req) {
    char t[32]; time_t now = time(NULL);
    strftime(t, sizeof t, "%Y-%m-%d %H:%M:%S", localtime(&now));
    printf("%s client=%s request=%.60s\n", t, ip, req);
    fflush(stdout);
}

static void serve(int cfd, const char *ip) {
    char buf[BUF] = {0};
    ssize_t n = recv(cfd, buf, BUF - 1, 0);
    if (n <= 0) return;
    buf[strcspn(buf, "\r\n")] = '\0';
    log_line(ip, buf);

    char *field[7] = {0};
    int k = 0;
    char *save, *tok = strtok_r(buf, "|", &save);
    while (tok && k < 7) { field[k++] = tok; tok = strtok_r(NULL, "|", &save); }

    dup2(cfd, STDOUT_FILENO);            /* everything crts.sh prints goes to the client */
    dup2(cfd, STDERR_FILENO);

    if (k == 6 && strcmp(field[0], "ADD") == 0)
        execl(crts_path, "crts.sh", "add", field[1], field[2], field[3], field[4], field[5], (char *)NULL);
    else if (k == 2 && strcmp(field[0], "STATUS") == 0)
        execl(crts_path, "crts.sh", "status", field[1], (char *)NULL);
    else if (k == 1 && strcmp(field[0], "STATS") == 0)
        execl(crts_path, "crts.sh", "stats", (char *)NULL);
    else {
        printf("ERROR bad request. Use ADD|login|name|category|priority|desc, STATUS|id or STATS\n");
        fflush(stdout);
        return;
    }
    perror("exec crts.sh");
}

int main(int argc, char *argv[]) {
    int port = argc > 1 ? atoi(argv[1]) : 5050;

    char exe[PATH_MAX];
    ssize_t len = readlink("/proc/self/exe", exe, sizeof exe - 1);
    if (len < 0) { perror("readlink"); return 1; }
    exe[len] = '\0';
    snprintf(crts_path, sizeof crts_path, "%s/../crts.sh", dirname(exe));

    struct sigaction sa = {0};
    sa.sa_handler = on_child; sa.sa_flags = SA_RESTART;
    sigaction(SIGCHLD, &sa, NULL);
    sa.sa_handler = on_stop;  sa.sa_flags = 0;
    sigaction(SIGINT, &sa, NULL);
    sigaction(SIGTERM, &sa, NULL);

    int sfd = socket(AF_INET, SOCK_STREAM, 0);                 /* 1. socket */
    if (sfd < 0) { perror("socket"); return 1; }
    int on = 1;
    setsockopt(sfd, SOL_SOCKET, SO_REUSEADDR, &on, sizeof on);

    struct sockaddr_in addr = {0};
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_ANY);
    addr.sin_port = htons(port);
    if (bind(sfd, (struct sockaddr *)&addr, sizeof addr) < 0) { perror("bind"); return 1; }   /* 2. bind */
    if (listen(sfd, 10) < 0) { perror("listen"); return 1; }                               /* 3. listen */

    printf("CRTS socket server PID %d listening on port %d\n", getpid(), port);
    fflush(stdout);

    while (running) {
        struct sockaddr_in cli; socklen_t cl = sizeof cli;
        int cfd = accept(sfd, (struct sockaddr *)&cli, &cl);                                /* 4. accept */
        if (cfd < 0) { if (errno == EINTR) continue; perror("accept"); break; }

        char ip[INET_ADDRSTRLEN];
        inet_ntop(AF_INET, &cli.sin_addr, ip, sizeof ip);

        pid_t pid = fork();                                                                 /* 5. fork */
        if (pid == 0) {          /* child: handle this client only */
            close(sfd);
            serve(cfd, ip);
            close(cfd);
            _exit(0);
        } else if (pid < 0) {
            perror("fork");
        }
        close(cfd);              /* parent goes back to accept() */
    }
    close(sfd);
    printf("Socket server stopped.\n");
    return 0;
}
