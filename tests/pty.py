"""Run a command with a terminal: pty.py OUT ANSWER COMMAND...

The terminal is its stdin and stderr, and what it shows is printed. The command's
stdout goes to file OUT. At the "[y/N]" prompt, run $ON_PROMPT and type ANSWER,
where EOF means Ctrl-D.
"""

import os, pty, select, signal, sys

out, answer, cmd = sys.argv[1], sys.argv[2], sys.argv[3:]
pid, fd = pty.fork()
if pid == 0:
    os.dup2(os.open(out, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), 1)
    os.execv(cmd[0], cmd)
seen, answered = b"", False
while True:
    if not select.select([fd], [], [], 30)[0]:
        os.kill(pid, signal.SIGKILL)
        break
    try:
        data = os.read(fd, 1024)
    except OSError:  # Linux reports the end this way
        break
    if not data:
        break
    seen += data
    if not answered and b"[y/N]" in seen:
        os.system(os.environ.get("ON_PROMPT", ":"))
        os.write(fd, b"\x04" if answer == "EOF" else answer.encode() + b"\n")
        answered = True
status = os.waitpid(pid, 0)[1]
sys.stdout.buffer.write(seen.replace(b"\r", b""))
sys.exit(os.WEXITSTATUS(status) if os.WIFEXITED(status) else 99)
