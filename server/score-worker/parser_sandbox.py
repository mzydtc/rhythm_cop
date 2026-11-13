import ctypes
import errno
import os
import sys

# Restrict only the parser and descendants. The HTTP worker still needs sockets.
seccomp = ctypes.CDLL("libseccomp.so.2")
seccomp.seccomp_init.argtypes = [ctypes.c_uint32]
seccomp.seccomp_init.restype = ctypes.c_void_p
seccomp.seccomp_syscall_resolve_name.argtypes = [ctypes.c_char_p]
seccomp.seccomp_rule_add.argtypes = [
    ctypes.c_void_p, ctypes.c_uint32, ctypes.c_int, ctypes.c_uint
]
seccomp.seccomp_load.argtypes = [ctypes.c_void_p]
seccomp.seccomp_release.argtypes = [ctypes.c_void_p]

context = seccomp.seccomp_init(0x7FFF0000)  # SCMP_ACT_ALLOW
if not context:
    sys.exit(70)
try:
    for name in (b"socket", b"io_uring_setup"):
        syscall = seccomp.seccomp_syscall_resolve_name(name)
        if syscall < 0 or seccomp.seccomp_rule_add(context, 0x00050000 | errno.EPERM, syscall, 0) < 0:
            sys.exit(70)
    if seccomp.seccomp_load(context) < 0:
        sys.exit(70)
finally:
    seccomp.seccomp_release(context)

if len(sys.argv) == 5:
    node = "/usr/local/bin/node"
    os.execve(node, [node, "/worker/render_score.mjs", *sys.argv[1:]], os.environ)
os.execve("/worker/parse-score", ["/worker/parse-score", sys.argv[1]], os.environ)
