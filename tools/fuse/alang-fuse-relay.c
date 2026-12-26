// alang-fuse-relay: a file system of alang (lib/fuse.al) on macOS.
//
// macFUSE and FUSE-T have no interface for a program but their C library
// (libfuse, the API of FUSE 2.6).  The program of alang starts this relay
// with a socket as its descriptor 3; the relay mounts with libfuse and
// passes every request of libfuse over the socket, one at a time, in the
// layout of the protocol of FUSE that the kernel of Linux uses
// (<linux/fuse.h>, 7.x), with one difference: the node of a request is 0,
// and the paths stand after its fixed part, where Linux has the name of an
// entry.  The answers come back in Linux's layout too, and the relay gives
// them to libfuse.  lib/fuse.al answers both, so a file system of alang is
// the same program on Linux, FreeBSD and macOS.
//
//   alang-fuse-relay [-d] [-o OPTIONS] MOUNTPOINT
//
// with the environment ALANG_FUSE_FD (the socket, default 3) and
// ALANG_FUSE_NAME (the name of the file system).  -d: libfuse's lines for
// every request.  The relay ends when the file system is unmounted, and
// unmounts it when the program of alang ends.  tools/fuse/build.sh builds
// it (with macFUSE, or FUSE-T when there is no macFUSE).

#define FUSE_USE_VERSION 26
#define _FILE_OFFSET_BITS 64

#include <errno.h>
#include <fuse.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/event.h>
#include <sys/mount.h>
#include <sys/socket.h>
#include <sys/xattr.h>
#include <unistd.h>

// The kinds of requests, as in <linux/fuse.h>.
enum {
	OP_GETATTR = 3, OP_SETATTR = 4, OP_READLINK = 5, OP_SYMLINK = 6,
	OP_MKNOD = 8, OP_MKDIR = 9, OP_UNLINK = 10, OP_RMDIR = 11,
	OP_RENAME = 12, OP_OPEN = 14, OP_READ = 15, OP_WRITE = 16,
	OP_STATFS = 17, OP_RELEASE = 18, OP_INIT = 26, OP_OPENDIR = 27,
	OP_READDIR = 28, OP_RELEASEDIR = 29, OP_CREATE = 35, OP_DESTROY = 38
};

// Bits of fuse_setattr_in.valid.
enum {
	SET_MODE = 1, SET_UID = 2, SET_GID = 4, SET_SIZE = 8,
	SET_ATIME = 16, SET_MTIME = 32
};

#define IN_HEADER 40
#define OUT_HEADER 16
// The most bytes of a read or a write, and the room for a message.
#define MAX_IO 131072
#define BUF (MAX_IO + 8192)

static int g_fd = 3;
static uint64_t g_unique = 0;
static unsigned char g_req[BUF + 2 * PATH_MAX];
static unsigned char g_rep[BUF];
static const char *g_mountpoint;

static void put32(unsigned char *p, uint32_t v) { memcpy(p, &v, 4); }
static void put64(unsigned char *p, uint64_t v) { memcpy(p, &v, 8); }
static uint32_t get32(const unsigned char *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static uint64_t get64(const unsigned char *p) { uint64_t v; memcpy(&v, p, 8); return v; }

static int write_all(const unsigned char *p, size_t n)
{
	while (n > 0) {
		ssize_t k = write(g_fd, p, n);
		if (k < 0 && errno == EINTR)
			continue;
		if (k <= 0)
			return -1;
		p += k;
		n -= (size_t)k;
	}
	return 0;
}

static int read_all(unsigned char *p, size_t n)
{
	while (n > 0) {
		ssize_t k = read(g_fd, p, n);
		if (k < 0 && errno == EINTR)
			continue;
		if (k <= 0)
			return -1;
		p += k;
		n -= (size_t)k;
	}
	return 0;
}

// The program of alang is gone: stop serving.
static int gone(void)
{
	struct fuse_context *c = fuse_get_context();
	if (c != NULL && c->fuse != NULL)
		fuse_exit(c->fuse);
	return -EIO;
}

// One request: the header, the fixed part, data, and up to two paths.
// The answer's bytes after its header go to out (at most cap of them;
// *len says how many came).  0, or the error of the answer (negative).
static int call(uint32_t op, const void *fixed, size_t nfixed,
		const void *data, size_t ndata, const char *p1, const char *p2,
		void *out, size_t cap, size_t *len)
{
	size_t n1 = p1 ? strlen(p1) + 1 : 0;
	size_t n2 = p2 ? strlen(p2) + 1 : 0;
	size_t total = IN_HEADER + nfixed + ndata + n1 + n2;
	struct fuse_context *c = fuse_get_context();
	unsigned char *p = g_req;

	if (total > sizeof g_req)
		return -ENAMETOOLONG;
	memset(p, 0, IN_HEADER);
	put32(p, (uint32_t)total);
	put32(p + 4, op);
	put64(p + 8, ++g_unique);
	put64(p + 16, 0);
	if (c != NULL) {
		put32(p + 24, c->uid);
		put32(p + 28, c->gid);
		put32(p + 32, (uint32_t)c->pid);
	}
	p += IN_HEADER;
	if (nfixed > 0)
		memcpy(p, fixed, nfixed), p += nfixed;
	if (ndata > 0)
		memcpy(p, data, ndata), p += ndata;
	if (n1 > 0)
		memcpy(p, p1, n1), p += n1;
	if (n2 > 0)
		memcpy(p, p2, n2), p += n2;
	if (write_all(g_req, total) != 0)
		return gone();

	unsigned char head[OUT_HEADER];
	if (read_all(head, OUT_HEADER) != 0)
		return gone();
	uint32_t rlen = get32(head);
	int32_t error = (int32_t)get32(head + 4);
	if (rlen < OUT_HEADER || rlen - OUT_HEADER > BUF)
		return gone();
	size_t body = rlen - OUT_HEADER;
	// the bytes that fit go to out, the rest is read and dropped
	size_t keep = body < cap ? body : cap;
	if (keep > 0 && read_all(out, keep) != 0)
		return gone();
	if (body > keep && read_all(g_rep, body - keep) != 0)
		return gone();
	if (len != NULL)
		*len = keep;
	return error;
}

// struct fuse_attr of Linux (88 bytes) into a struct stat.
static void attr_to_stat(const unsigned char *a, struct stat *st)
{
	memset(st, 0, sizeof *st);
	st->st_ino = get64(a);
	st->st_size = (off_t)get64(a + 8);
	st->st_blocks = (blkcnt_t)get64(a + 16);
	st->st_atimespec.tv_sec = (time_t)get64(a + 24);
	st->st_mtimespec.tv_sec = (time_t)get64(a + 32);
	st->st_ctimespec.tv_sec = (time_t)get64(a + 40);
	st->st_atimespec.tv_nsec = get32(a + 48);
	st->st_mtimespec.tv_nsec = get32(a + 52);
	st->st_ctimespec.tv_nsec = get32(a + 56);
	st->st_mode = (mode_t)get32(a + 60);
	st->st_nlink = (nlink_t)get32(a + 64);
	st->st_uid = get32(a + 68);
	st->st_gid = get32(a + 72);
	st->st_rdev = (dev_t)get32(a + 76);
	st->st_blksize = (blksize_t)get32(a + 80);
}

static int r_getattr(const char *path, struct stat *st)
{
	unsigned char in[16] = {0};
	unsigned char out[104];
	size_t n = 0;
	int e = call(OP_GETATTR, in, sizeof in, NULL, 0, path, NULL, out, sizeof out, &n);
	if (e != 0)
		return e;
	if (n < 104)
		return -EIO;
	attr_to_stat(out + 16, st);
	return 0;
}

static int r_fgetattr(const char *path, struct stat *st, struct fuse_file_info *fi)
{
	(void)fi;
	return r_getattr(path, st);
}

static int r_readlink(const char *path, char *buf, size_t size)
{
	size_t n = 0;
	if (size == 0)
		return -EINVAL;
	int e = call(OP_READLINK, NULL, 0, NULL, 0, path, NULL, buf, size - 1, &n);
	if (e != 0)
		return e;
	buf[n] = 0;
	return 0;
}

static int r_mknod(const char *path, mode_t mode, dev_t rdev)
{
	unsigned char in[16] = {0};
	unsigned char out[128];
	put32(in, mode);
	put32(in + 4, (uint32_t)rdev);
	return call(OP_MKNOD, in, sizeof in, NULL, 0, path, NULL, out, sizeof out, NULL);
}

static int r_mkdir(const char *path, mode_t mode)
{
	unsigned char in[8] = {0};
	unsigned char out[128];
	put32(in, mode);
	return call(OP_MKDIR, in, sizeof in, NULL, 0, path, NULL, out, sizeof out, NULL);
}

static int r_unlink(const char *path)
{
	return call(OP_UNLINK, NULL, 0, NULL, 0, path, NULL, NULL, 0, NULL);
}

static int r_rmdir(const char *path)
{
	return call(OP_RMDIR, NULL, 0, NULL, 0, path, NULL, NULL, 0, NULL);
}

// Linux sends the name of the link first, then its target.
static int r_symlink(const char *target, const char *path)
{
	unsigned char out[128];
	return call(OP_SYMLINK, NULL, 0, NULL, 0, path, target, out, sizeof out, NULL);
}

static int r_rename(const char *from, const char *to)
{
	unsigned char in[8] = {0};
	return call(OP_RENAME, in, sizeof in, NULL, 0, from, to, NULL, 0, NULL);
}

static int r_link(const char *from, const char *to)
{
	(void)from;
	(void)to;
	return -ENOTSUP;
}

static int setattr(const char *path, uint32_t valid, uint64_t size, uint32_t mode,
		   uint32_t uid, uint32_t gid, const struct timespec *tv)
{
	unsigned char in[88] = {0};
	unsigned char out[104];
	put32(in, valid);
	put64(in + 16, size);
	if (tv != NULL) {
		put64(in + 32, (uint64_t)tv[0].tv_sec);
		put64(in + 40, (uint64_t)tv[1].tv_sec);
		put32(in + 56, (uint32_t)tv[0].tv_nsec);
		put32(in + 60, (uint32_t)tv[1].tv_nsec);
	}
	put32(in + 68, mode);
	put32(in + 76, uid);
	put32(in + 80, gid);
	return call(OP_SETATTR, in, sizeof in, NULL, 0, path, NULL, out, sizeof out, NULL);
}

static int r_chmod(const char *path, mode_t mode)
{
	return setattr(path, SET_MODE, 0, mode, 0, 0, NULL);
}

static int r_chown(const char *path, uid_t uid, gid_t gid)
{
	uint32_t valid = 0;
	if (uid != (uid_t)-1)
		valid |= SET_UID;
	if (gid != (gid_t)-1)
		valid |= SET_GID;
	if (valid == 0)
		return 0;
	return setattr(path, valid, 0, 0, uid, gid, NULL);
}

static int r_truncate(const char *path, off_t size)
{
	return setattr(path, SET_SIZE, (uint64_t)size, 0, 0, 0, NULL);
}

static int r_ftruncate(const char *path, off_t size, struct fuse_file_info *fi)
{
	(void)fi;
	return r_truncate(path, size);
}

static int r_utimens(const char *path, const struct timespec tv[2])
{
	return setattr(path, SET_ATIME | SET_MTIME, 0, 0, 0, 0, tv);
}

// fuse_open_out: the handle, and FOPEN_DIRECT_IO (1).
static void opened(const unsigned char *out, struct fuse_file_info *fi)
{
	fi->fh = get64(out);
	if (get32(out + 8) & 1)
		fi->direct_io = 1;
}

static int r_open(const char *path, struct fuse_file_info *fi)
{
	unsigned char in[8] = {0};
	unsigned char out[16];
	size_t n = 0;
	put32(in, (uint32_t)fi->flags);
	int e = call(OP_OPEN, in, sizeof in, NULL, 0, path, NULL, out, sizeof out, &n);
	if (e == 0 && n >= 16)
		opened(out, fi);
	return e;
}

static int r_create(const char *path, mode_t mode, struct fuse_file_info *fi)
{
	unsigned char in[16] = {0};
	unsigned char out[144];
	size_t n = 0;
	put32(in, (uint32_t)fi->flags);
	put32(in + 4, mode);
	int e = call(OP_CREATE, in, sizeof in, NULL, 0, path, NULL, out, sizeof out, &n);
	if (e == 0 && n >= 144)
		opened(out + 128, fi);
	return e;
}

static int r_read(const char *path, char *buf, size_t size, off_t off, struct fuse_file_info *fi)
{
	unsigned char in[40] = {0};
	size_t n = 0;
	if (size > MAX_IO)
		size = MAX_IO;
	put64(in, fi->fh);
	put64(in + 8, (uint64_t)off);
	put32(in + 16, (uint32_t)size);
	int e = call(OP_READ, in, sizeof in, NULL, 0, path, NULL, buf, size, &n);
	return e != 0 ? e : (int)n;
}

static int r_write(const char *path, const char *buf, size_t size, off_t off,
		   struct fuse_file_info *fi)
{
	unsigned char in[40] = {0};
	unsigned char out[8];
	size_t n = 0;
	if (size > MAX_IO)
		size = MAX_IO;
	put64(in, fi->fh);
	put64(in + 8, (uint64_t)off);
	put32(in + 16, (uint32_t)size);
	int e = call(OP_WRITE, in, sizeof in, buf, size, path, NULL, out, sizeof out, &n);
	if (e != 0)
		return e;
	return n >= 4 ? (int)get32(out) : -EIO;
}

static int r_statfs(const char *path, struct statvfs *sv)
{
	unsigned char out[80];
	size_t n = 0;
	int e = call(OP_STATFS, NULL, 0, NULL, 0, path, NULL, out, sizeof out, &n);
	if (e != 0)
		return e;
	if (n < 56)
		return -EIO;
	memset(sv, 0, sizeof *sv);
	sv->f_blocks = (fsblkcnt_t)get64(out);
	sv->f_bfree = (fsblkcnt_t)get64(out + 8);
	sv->f_bavail = (fsblkcnt_t)get64(out + 16);
	sv->f_files = (fsfilcnt_t)get64(out + 24);
	sv->f_ffree = (fsfilcnt_t)get64(out + 32);
	sv->f_favail = (fsfilcnt_t)get64(out + 32);
	sv->f_bsize = get32(out + 40);
	sv->f_namemax = get32(out + 44);
	sv->f_frsize = get32(out + 48);
	return 0;
}

static int release(uint32_t op, const char *path, struct fuse_file_info *fi)
{
	unsigned char in[24] = {0};
	put64(in, fi->fh);
	put32(in + 8, (uint32_t)fi->flags);
	return call(op, in, sizeof in, NULL, 0, path, NULL, NULL, 0, NULL);
}

static int r_release(const char *path, struct fuse_file_info *fi)
{
	return release(OP_RELEASE, path, fi);
}

static int r_releasedir(const char *path, struct fuse_file_info *fi)
{
	return release(OP_RELEASEDIR, path, fi);
}

static int r_opendir(const char *path, struct fuse_file_info *fi)
{
	unsigned char in[8] = {0};
	unsigned char out[16];
	size_t n = 0;
	put32(in, (uint32_t)fi->flags);
	int e = call(OP_OPENDIR, in, sizeof in, NULL, 0, path, NULL, out, sizeof out, &n);
	if (e == 0 && n >= 16)
		fi->fh = get64(out);
	return e;
}

// Every name of the directory, in parts of 8 KiB of struct fuse_dirent.
static int r_readdir(const char *path, void *buf, fuse_fill_dir_t filler, off_t offset,
		     struct fuse_file_info *fi)
{
	static unsigned char out[8192];
	uint64_t at = 0;
	(void)offset;
	for (;;) {
		unsigned char in[40] = {0};
		size_t n = 0;
		put64(in, fi->fh);
		put64(in + 8, at);
		put32(in + 16, sizeof out);
		int e = call(OP_READDIR, in, sizeof in, NULL, 0, path, NULL, out, sizeof out, &n);
		if (e != 0)
			return e;
		if (n == 0)
			return 0;
		size_t i = 0;
		while (i + 24 <= n) {
			uint32_t len = get32(out + i + 16);
			uint32_t type = get32(out + i + 20);
			char name[256];
			struct stat st;
			if (len > 255 || i + 24 + len > n)
				return -EIO;
			memcpy(name, out + i + 24, len);
			name[len] = 0;
			memset(&st, 0, sizeof st);
			st.st_ino = get64(out + i);
			st.st_mode = (mode_t)(type << 12);
			at = get64(out + i + 8);
			if (filler(buf, name, &st, 0) != 0)
				return 0;
			i += (24 + len + 7) & ~(size_t)7;
		}
	}
}

static int r_ok(const char *path, struct fuse_file_info *fi)
{
	(void)path;
	(void)fi;
	return 0;
}

static int r_fsync(const char *path, int data, struct fuse_file_info *fi)
{
	(void)path;
	(void)data;
	(void)fi;
	return 0;
}

static int r_access(const char *path, int mask)
{
	(void)path;
	(void)mask;
	return 0;
}

// Extended attributes: the file system has none, and one that is set is
// dropped.  (ENOTSUP would make macOS keep them in AppleDouble files,
// ._NAME, which noappledouble refuses: cp would fail to copy them.)
static int r_setxattr(const char *path, const char *name, const char *value, size_t size,
		      int flags, uint32_t position)
{
	(void)path, (void)name, (void)value, (void)size, (void)flags, (void)position;
	return 0;
}

static int r_getxattr(const char *path, const char *name, char *value, size_t size,
		      uint32_t position)
{
	(void)path, (void)name, (void)value, (void)size, (void)position;
	return -ENOATTR;
}

static int r_listxattr(const char *path, char *list, size_t size)
{
	(void)path, (void)list, (void)size;
	return 0;
}

static int r_removexattr(const char *path, const char *name)
{
	(void)path, (void)name;
	return -ENOATTR;
}

// Unmount when the program of alang, the parent, ends.
static void *watch(void *arg)
{
	pid_t parent = (pid_t)(intptr_t)arg;
	int kq = kqueue();
	struct kevent ev;
	if (kq >= 0) {
		EV_SET(&ev, parent, EVFILT_PROC, EV_ADD | EV_ONESHOT, NOTE_EXIT, 0, NULL);
		if (kevent(kq, &ev, 1, NULL, 0, NULL) == 0)
			kevent(kq, NULL, 0, &ev, 1, NULL);
	}
	if (g_mountpoint != NULL && unmount(g_mountpoint, 0) != 0)
		unmount(g_mountpoint, MNT_FORCE);
	return NULL;
}

static void *r_init(struct fuse_conn_info *conn)
{
	unsigned char in[64] = {0};
	unsigned char out[64];
	pthread_t t;
	(void)conn;
	put32(in, 7);
	put32(in + 4, 31);
	put32(in + 8, MAX_IO);
	call(OP_INIT, in, sizeof in, NULL, 0, NULL, NULL, out, sizeof out, NULL);
	if (pthread_create(&t, NULL, watch, (void *)(intptr_t)getppid()) == 0)
		pthread_detach(t);
	return NULL;
}

static void r_destroy(void *data)
{
	(void)data;
	call(OP_DESTROY, NULL, 0, NULL, 0, NULL, NULL, NULL, 0, NULL);
}

static struct fuse_operations ops = {
	.getattr = r_getattr,
	.fgetattr = r_fgetattr,
	.readlink = r_readlink,
	.mknod = r_mknod,
	.mkdir = r_mkdir,
	.unlink = r_unlink,
	.rmdir = r_rmdir,
	.symlink = r_symlink,
	.rename = r_rename,
	.link = r_link,
	.chmod = r_chmod,
	.chown = r_chown,
	.truncate = r_truncate,
	.ftruncate = r_ftruncate,
	.utimens = r_utimens,
	.open = r_open,
	.create = r_create,
	.read = r_read,
	.write = r_write,
	.statfs = r_statfs,
	.flush = r_ok,
	.release = r_release,
	.fsync = r_fsync,
	.opendir = r_opendir,
	.readdir = r_readdir,
	.releasedir = r_releasedir,
	.fsyncdir = r_fsync,
	.access = r_access,
	.setxattr = r_setxattr,
	.getxattr = r_getxattr,
	.listxattr = r_listxattr,
	.removexattr = r_removexattr,
	.init = r_init,
	.destroy = r_destroy,
};

int main(int argc, char **argv)
{
	const char *fd = getenv("ALANG_FUSE_FD");
	const char *name = getenv("ALANG_FUSE_NAME");
	static char opts[1024];
	char *args[64];
	int n = 0;

	if (argc < 2 || argc > 50) {
		fprintf(stderr, "usage: alang-fuse-relay [-d] [-o OPTIONS] MOUNTPOINT\n"
				"(lib/fuse.al starts it, with its socket as descriptor 3)\n");
		return 2;
	}
	if (fd != NULL)
		g_fd = atoi(fd);
	if (name == NULL || name[0] == 0 || strchr(name, ',') != NULL || strlen(name) > 200)
		name = "alang";
	g_mountpoint = argv[argc - 1];
	// macFUSE: a local volume (else every program needs the permission of
	// network volumes to read it) without AppleDouble files (._NAME)
#ifdef RELAY_MACFUSE
	snprintf(opts, sizeof opts, "fsname=%s,volname=%s,default_permissions,local,noappledouble",
		 name, name);
#else
	snprintf(opts, sizeof opts, "fsname=%s,volname=%s,default_permissions", name, name);
#endif
	args[n++] = argv[0];
	args[n++] = "-f";
	args[n++] = "-s";
	args[n++] = "-o";
	args[n++] = opts;
	for (int i = 1; i < argc; i++)
		args[n++] = argv[i];
	args[n] = NULL;
	return fuse_main(n, args, &ops, NULL);
}
