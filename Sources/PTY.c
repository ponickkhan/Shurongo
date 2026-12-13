#include <util.h>
#include <unistd.h>
#include <signal.h>
#include <sys/ioctl.h>

// Construct arguments and environment before fork. No Swift runtime work in the child.
int start_terminal(int *master, char **args, char **env, const char *directory, int cols, int rows) {
    struct winsize size = { .ws_row = rows, .ws_col = cols };
    pid_t pid = forkpty(master, NULL, NULL, &size);
    if (pid == 0) {
        signal(SIGPIPE, SIG_DFL);
        if (chdir(directory) != 0) _exit(126);
        execve(args[0], args, env);
        _exit(127);
    }
    return pid;
}
void resize_terminal(int master, int cols, int rows) {
    struct winsize size = { .ws_row = rows, .ws_col = cols };
    ioctl(master, TIOCSWINSZ, &size);
}
