"""A program on a pseudo-terminal, for the tests of what reads keys
(lib/lineedit.al): the line editor's own test, the chats of the language
models, of the bots and of the agents.

    t = Term([program, '--chat'])           # TERM is xterm-256color
    t.expect(b'> ')                         # reads until this was written
    t.modes() == KEYS                       # the keys come one by one
    t.send(b'hello\r')
    rc, same = t.end()                      # its status; the modes are
                                            # those from before

cols and rows give the terminal its size, term the TERM of the program
('dumb': a terminal without control sequences), env more variables, and
errors a file for the standard error (else a pipe, t.proc.stderr).
ctty=True makes the terminal the program's own, so that /dev/tty is it.
own=True also plays the part of a shell: the program runs in a group of
its own that has the terminal, and when it stops (Ctrl-Z) the helper
writes "stopped lines=1 shown=1" on the standard error (the modes it
found), and lets the program go on; at its end "ended lines=1 shown=1".
"""
import fcntl
import os
import pty
import select
import struct
import subprocess
import sys
import termios
import time

# (whole lines, shown as typed, Ctrl-C a signal) as Term.modes gives them
LINES, KEYS = (True, True, True), (False, False, False)


class Term:
    """The program on a pseudo-terminal."""

    def __init__(self, args, cols=80, rows=24, term='xterm-256color', own=False, ctty=False, env=None, errors=None):
        self.master, self.slave = pty.openpty()
        fcntl.ioctl(self.master, termios.TIOCSWINSZ, struct.pack('HHHH', rows, cols, 0, 0))
        self.before = termios.tcgetattr(self.slave)
        full = dict(env or {})
        full.setdefault('PATH', os.environ.get('PATH', ''))
        full['TERM'] = term
        self.seen = b''
        self.own = own or ctty
        err = errors if errors is not None else subprocess.PIPE

        def child():
            # the terminal is the program's own
            os.setsid()
            fcntl.ioctl(0, termios.TIOCSCTTY, 0)
        if own:
            # and the program has a group of its own in front, as a shell
            # starts it
            self.proc = subprocess.Popen([sys.executable, '-c', SHELL] + args, stdin=self.slave, stdout=self.slave,
                                         stderr=err, env=full, preexec_fn=child)
        elif ctty:
            self.proc = subprocess.Popen(args, stdin=self.slave, stdout=self.slave, stderr=err, env=full,
                                         preexec_fn=child)
        else:
            self.proc = subprocess.Popen(args, stdin=self.slave, stdout=self.slave, stderr=err, env=full,
                                         start_new_session=True)

    def send(self, data):
        os.write(self.master, data)

    def expect(self, what, seconds=10):
        """Reads until what was written: true when it came."""
        end = time.time() + seconds
        while what not in self.seen:
            left = end - time.time()
            if left <= 0 or not select.select([self.master], [], [], left)[0]:
                return False
            try:
                piece = os.read(self.master, 65536)
            except OSError:
                return False
            if not piece:
                return False
            self.seen += piece
        self.seen = self.seen[self.seen.index(what) + len(what):]
        return True

    def modes(self):
        """(lines, shown, signals) of the terminal now."""
        l = termios.tcgetattr(self.slave)[3]
        return (bool(l & termios.ICANON), bool(l & termios.ECHO), bool(l & termios.ISIG))

    def wait_modes(self, want, seconds=5):
        end = time.time() + seconds
        while self.modes() != want and time.time() < end:
            time.sleep(0.01)
        return self.modes() == want

    def end(self, seconds=10):
        # what it still writes is read: a program that ends with its
        # terminal waits until the terminal has taken all of it
        end = time.time() + seconds
        while self.proc.poll() is None and time.time() < end:
            if select.select([self.master], [], [], 0.05)[0]:
                try:
                    self.seen += os.read(self.master, 65536)
                except OSError:
                    pass
        rc = self.proc.poll()
        if rc is None:
            self.proc.kill()
            self.proc.wait()
            rc = -1
        # (macOS sets PENDIN by itself when whole lines come back)
        try:
            after = termios.tcgetattr(self.slave)
            after[3] &= ~termios.PENDIN
            same = after == self.before
        except termios.error:
            # a terminal whose session has ended is gone (own: the part of
            # the shell says how the program left it)
            same = self.own
        os.close(self.master)
        os.close(self.slave)
        return rc, same


# The part of a shell: the program in a group of its own that has the
# terminal; when the program stops, the modes of the terminal are written
# down, and the program goes on.
SHELL = r'''
import os, signal, sys, termios, time
signal.signal(signal.SIGTTOU, signal.SIG_IGN)
pid = os.fork()
if pid == 0:
    os.setpgid(0, 0)
    os.tcsetpgrp(0, os.getpid())
    signal.signal(signal.SIGTTOU, signal.SIG_DFL)
    os.execv(sys.argv[1], sys.argv[1:])
try:
    os.setpgid(pid, pid)
except OSError:
    pass
while True:
    _, st = os.waitpid(pid, os.WUNTRACED)
    if os.WIFSTOPPED(st):
        l = termios.tcgetattr(0)[3]
        sys.stderr.write("stopped lines=%d shown=%d\n" % (bool(l & termios.ICANON), bool(l & termios.ECHO)))
        sys.stderr.flush()
        time.sleep(0.2)
        os.tcsetpgrp(0, pid)
        os.kill(-pid, signal.SIGCONT)
    else:
        l = termios.tcgetattr(0)[3]
        sys.stderr.write("ended lines=%d shown=%d\n" % (bool(l & termios.ICANON), bool(l & termios.ECHO)))
        sys.stderr.flush()
        sys.exit(os.WEXITSTATUS(st) if os.WIFEXITED(st) else 99)
'''
