#!/usr/bin/env python3
"""SSH to CIBLE using subprocess + PTY"""
import pty, os, select, time, subprocess

cmd = (
    "echo '===ISO_SIZE==='; "
    "ls -lh /tmp/live-build-v27-out/AlmaLinux-8-Live-Custom-v27.iso 2>/dev/null; "
    "echo '===DRACUT_DEBUG==='; "
    "grep -n 'debug' /usr/lib/python3.6/site-packages/pylorax/creator.py 2>/dev/null | head -10; "
    "echo '===DRACUT_DEFAULT==='; "
    "grep 'DRACUT_DEFAULT' /usr/lib/python3.6/site-packages/pylorax/creator.py 2>/dev/null; "
    "echo '===HTTP==='; "
    "ps aux | grep 'http.server' | grep -v grep; "
    "echo '===KERNEL==='; "
    "uname -r; "
    "echo '===INSTALL_IMG==='; "
    "ls -lh /tmp/live-build-v27-out/images/install.img 2>/dev/null; "
    "echo '===ALL_ISOS==='; "
    "ls -lh /tmp/live-build-v2*/AlmaLinux-8-Live-Custom-v*.iso 2>/dev/null; "
    "echo '===LATEST_LOG==='; "
    "ls -lt /tmp/live-build-v27*.log 2>/dev/null | head -3; "
    "echo '===DONE==='"
)

master_fd, slave_fd = pty.openpty()

proc = subprocess.Popen(
    ['ssh', '-o', 'StrictHostKeyChecking=no', '-o', 'UserKnownHostsFile=/dev/null',
     '-tt', 'claude@192.168.88.142', cmd],
    stdin=slave_fd, stdout=slave_fd, stderr=slave_fd,
    close_fds=True,
    preexec_fn=os.setsid,
)

os.close(slave_fd)

buf = b''
pw = 0
deadline = time.time() + 30

try:
    while time.time() < deadline:
        r, _, _ = select.select([master_fd], [], [], 1.0)
        if r:
            try:
                d = os.read(master_fd, 4096)
                if not d:
                    break
                buf += d
            except OSError:
                break
        if b'assword' in buf and pw < 10:
            time.sleep(0.3)
            os.write(master_fd, b'Poiupoiu01.\n')
            pw += 1
            time.sleep(0.4)
except Exception as e:
    buf += f"\n---EXCEPTION: {e}---\n".encode()

proc.terminate()
os.close(master_fd)

# Clean output
import re
out = buf.decode('utf-8', errors='replace')
out = re.sub(r'\x1b\[[0-9;]*m', '', out)
out = re.sub(r'[^\n]*[Pp]assword[^\n]*\n', '', out)
print(out)
