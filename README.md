# Complaint Registration and Tracking System (CRTS)

Course project for **24CSA687 – Linux Programming**, Amrita School of Computing, Mysuru Campus.

**Team:** Ashish A.P · Swathi K · Sreya Padmam

A multi-user, terminal-based complaint system built entirely with Linux tools.
Students register complaints and track them by ID; an administrator assigns,
updates, reports on, exports and backs up complaints.

## Linux concepts used
| Course outcome | Used in this project |
|---|---|
| CO1 – Files and directories | mkdir, chmod (600/640/660/750), soft and hard links |
| CO2 – General utilities | grep, sed, awk, whoami, tty, uname, I/O redirection |
| CO3 – Shell scripting | case/while menus, functions, here documents, trap, debugging |
| CO4 – Processes and IPC | flock locking, named pipe (FIFO), shared memory + semaphore, TCP sockets, ps/kill |

## Project files
```
crts.sh                 main program (menus, admin panel, command line)
setup.sh                installer: folders, permissions, links, compiles C code
lib/common.sh           shared settings, logging, locking, validation
server/fifo_server.sh   named-pipe queue server
server/fifo_client.sh   named-pipe client
c/shm_stats.c           shared-memory statistics with semaphore
c/sock_server.c         TCP socket server (fork per client)
c/sock_client.c         TCP socket client
c/Makefile              builds the C programs
```

## How to run (Linux / WSL)
```
chmod +x setup.sh crts.sh server/*.sh
./setup.sh      # sets up folders and permissions, asks for an admin password, compiles C code
./crts.sh       # start the interactive menu
```
