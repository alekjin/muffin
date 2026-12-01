/*
 * Open a device node through /usr/libexec/authopen, which shows the standard
 * macOS administrator prompt and hands the opened descriptor back over a
 * socket (SCM_RIGHTS). Lets an unprivileged app write /dev/rdiskN.
 */
#include <errno.h>
#include <fcntl.h>
#include <spawn.h>
#include <string.h>
#include <stdio.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

#include "include/cmuffin.h"

extern char **environ;

int muffin_authopen(const char *path, int flags)
{
	int sv[2], fd = -1, status;
	char flagstr[16];
	pid_t pid;
	posix_spawn_file_actions_t actions;

	if (socketpair(AF_UNIX, SOCK_STREAM, 0, sv) != 0)
		return -1;
	snprintf(flagstr, sizeof(flagstr), "%d", flags);
	char *argv[] = { "/usr/libexec/authopen", "-stdoutpipe", "-o", flagstr, (char *)path, NULL };

	posix_spawn_file_actions_init(&actions);
	posix_spawn_file_actions_adddup2(&actions, sv[1], STDOUT_FILENO);
	posix_spawn_file_actions_addclose(&actions, sv[0]);
	if (sv[1] != STDOUT_FILENO)
		posix_spawn_file_actions_addclose(&actions, sv[1]);
	if (posix_spawn(&pid, argv[0], &actions, NULL, argv, environ) != 0) {
		posix_spawn_file_actions_destroy(&actions);
		close(sv[0]);
		close(sv[1]);
		return -1;
	}
	posix_spawn_file_actions_destroy(&actions);
	close(sv[1]);

	char data;
	char control[CMSG_SPACE(sizeof(int))];
	struct iovec iov = { &data, 1 };
	struct msghdr msg = { 0 };
	msg.msg_iov = &iov;
	msg.msg_iovlen = 1;
	msg.msg_control = control;
	msg.msg_controllen = sizeof(control);

	ssize_t n;
	do {
		n = recvmsg(sv[0], &msg, 0);
	} while (n < 0 && errno == EINTR);
	if (n > 0) {
		struct cmsghdr *cmsg = CMSG_FIRSTHDR(&msg);
		if (cmsg && cmsg->cmsg_level == SOL_SOCKET && cmsg->cmsg_type == SCM_RIGHTS)
			memcpy(&fd, CMSG_DATA(cmsg), sizeof(int));
	}
	close(sv[0]);
	while (waitpid(pid, &status, 0) < 0 && errno == EINTR)
		;
	return fd;
}
