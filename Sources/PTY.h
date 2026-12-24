int start_terminal(int *master, char **args, char **env, const char *directory, int cols, int rows);
void resize_terminal(int master, int cols, int rows);
int terminal_cwd(int pid, char *path, int capacity);
