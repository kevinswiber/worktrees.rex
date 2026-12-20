// A stand-in for an agent. It stays in its pane and runs each line it reads
// as a tool call. With an argument it runs that one call and exits, the way
// a shared daemon serves a pane from outside it. Never launch a real agent.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
int main(int argc, char **argv) {
    char pid[32];
    snprintf(pid, sizeof pid, "%d", getpid());
    setenv("AGENT_PID", pid, 1);
    if (argc > 1) {
        int status = system(argv[1]);
        return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
    }
    setbuf(stdout, NULL);
    char line[8192];
    while (fgets(line, sizeof line, stdin)) {
        line[strcspn(line, "\r\n")] = 0;
        if (!strcmp(line, "exit")) break;
        system(line);
    }
    return 0;
}
