/* ====================================================================
 * sock_client.c  -  Client for the CRTS socket server
 *
 *   sock_client <host> <port> ADD <login> <name> <category> <priority> "<desc>"
 *   sock_client <host> <port> STATUS <CMP-ID>
 *   sock_client <host> <port> STATS
 * ==================================================================== */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <netdb.h>
#include <sys/socket.h>

int main(int argc, char *argv[]) {
    if (argc < 4) {
        fprintf(stderr,
            "Usage: %s host port ADD login name category priority \"description\"\n"
            "       %s host port STATUS CMP-ID\n"
            "       %s host port STATS\n", argv[0], argv[0], argv[0]);
        return 1;
    }

    /* build the request line "CMD|arg1|arg2..." ('|' inside args is removed) */
    char req[1024] = "";
    for (int i = 3; i < argc; i++) {
        if (i > 3) strncat(req, "|", sizeof req - strlen(req) - 1);
        for (char *p = argv[i]; *p; p++) if (*p == '|' || *p == '\n') *p = ' ';
        strncat(req, argv[i], sizeof req - strlen(req) - 2);
    }
    strncat(req, "\n", sizeof req - strlen(req) - 1);

    struct addrinfo hints = {0}, *res;
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_STREAM;
    if (getaddrinfo(argv[1], argv[2], &hints, &res) != 0) { fprintf(stderr, "Unknown host\n"); return 1; }

    int fd = socket(res->ai_family, res->ai_socktype, 0);
    if (fd < 0 || connect(fd, res->ai_addr, res->ai_addrlen) < 0) {
        perror("connect"); freeaddrinfo(res); return 1;
    }
    freeaddrinfo(res);

    send(fd, req, strlen(req), 0);

    char buf[512];
    ssize_t n;
    while ((n = recv(fd, buf, sizeof buf - 1, 0)) > 0) {   /* print until server closes */
        buf[n] = '\0';
        fputs(buf, stdout);
    }
    close(fd);
    return 0;
}
