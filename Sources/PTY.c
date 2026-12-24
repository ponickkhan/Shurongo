#include <util.h>
#include <unistd.h>
#include <signal.h>
#include <spawn.h>
#include <errno.h>
#include <sys/ioctl.h>

// Build the file actions before forkpty. SETEXEC keeps the controlling TTY,
// process group and PID. The kernel closes everything except the PTY stdio.
int start_terminal(int *master, char **args, char **env, const char *directory, int cols, int rows) {
    struct winsize size = { .ws_row = rows, .ws_col = cols };
    posix_spawnattr_t attr;
    posix_spawn_file_actions_t actions;
    int error = posix_spawnattr_init(&attr);
    if (error) { errno = error; return -1; }
    error = posix_spawn_file_actions_init(&actions);
    if (error) {
        posix_spawnattr_destroy(&attr);
        errno = error;
        return -1;
    }
    error = posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETEXEC | POSIX_SPAWN_CLOEXEC_DEFAULT);
    for (int fd = STDIN_FILENO; !error && fd <= STDERR_FILENO; ++fd)
        error = posix_spawn_file_actions_addinherit_np(&actions, fd);

    pid_t pid = -1;
    if (!error) {
        pid = forkpty(master, NULL, NULL, &size);
        if (pid == 0) {
            signal(SIGPIPE, SIG_DFL);
            if (chdir(directory) != 0) _exit(126);
            posix_spawn(NULL, args[0], &actions, &attr, args, env);
            _exit(127);
        }
        if (pid < 0) error = errno;
    }
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attr);
    if (error) errno = error;
    return pid;
}
void resize_terminal(int master, int cols, int rows) {
    struct winsize size = { .ws_row = rows, .ws_col = cols };
    ioctl(master, TIOCSWINSZ, &size);
}

#include <libproc.h>
#include <string.h>

// Inspect only our own shell, never terminal output, arguments or environment.
int terminal_cwd(int pid, char *path, int capacity) {
    struct proc_vnodepathinfo info;
    if (pid <= 0 || capacity <= 0 ||
        proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, sizeof(info)) != sizeof(info)) return 0;
    const char *cwd = info.pvi_cdir.vip_path;
    size_t n = strnlen(cwd, sizeof(info.pvi_cdir.vip_path));
    if (!n || cwd[0] != '/' || n == sizeof(info.pvi_cdir.vip_path) || n >= (size_t)capacity) return 0;
    memcpy(path, cwd, n + 1);
    return 1;
}
