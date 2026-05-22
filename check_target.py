#!/usr/bin/env python3
"""Quick check of target machine state"""
import pty, os, fcntl, termios, time, select, base64

script = """#!/bin/bash
echo 'ALIVE'
free -h
grep Shmem /proc/meminfo
echo '---'
sed -n '/const DiskIndicator/,/getLabelText/p' /usr/share/gnome-shell/extensions/systemMonitor@gnome-shell-extensions.gcampax.github.com/extension.js | head -10
echo '---'
grep -i 'error\|exception' /var/log/messages 2>/dev/null | tail -5
"""

b64 = base64.b64encode(script.encode()).decode()
cmd = f"echo '{b64}' | base64 -d | sudo bash"

master_fd, slave_fd = pty.openpty()
pid = os.fork()
if pid == 0:
    os.close(master_fd); os.setsid()
    fcntl.ioctl(slave_fd, termios.TIOCSCTTY, 0)
    os.dup2(slave_fd, 0); os.dup2(slave_fd, 1); os.dup2(slave_fd, 2)
    os.close(slave_fd)
    os.execvp('ssh', ['ssh', '-o', 'StrictHostKeyChecking=no', '-o', 'UserKnownHostsFile=/dev/null', '-tt', 'liveuser@192.168.88.141', cmd])

os.close(slave_fd)
buf = b''; pw = 0; dl = time.time() + 30
while time.time() < dl:
    r, _, _ = select.select([master_fd], [], [], 0.5)
    if r:
        try:
            data = os.read(master_fd, 4096)
            if not data: break
            buf += data
            decoded = buf.decode('utf-8', errors='replace')
            if ('password' in decoded or 'Mot de passe' in decoded) and pw < 5:
                os.write(master_fd, b'azerty\n'); pw += 1; time.sleep(0.3); buf = b''
        except: break
    cpid, st = os.waitpid(pid, os.WNOHANG)
    if cpid == pid: break
while True:
    r, _, _ = select.select([master_fd], [], [], 0.3)
    if r:
        try:
            data = os.read(master_fd, 4096)
            if not data: break
            buf += data
        except: break
    else: break
os.close(master_fd)
print(buf.decode('utf-8', errors='replace'))
