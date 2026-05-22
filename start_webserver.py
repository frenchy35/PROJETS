#!/usr/bin/env python3
"""Start HTTP server on CIBLE to serve the ISO directory"""
import pty, os, fcntl, termios, time, select, sys

PASSWORD = "Poiupoiu01."
HOST = "192.168.88.142"
USER = "claude"

cmds = """
echo '=== START HTTP SERVER ON PORT 8888 ==='
cd /tmp/live-build-v27-out && nohup python3 -m http.server 8888 > /tmp/httpserver.log 2>&1 &
sleep 1
echo "Server PID: $(pgrep -f 'http.server 8888')"
echo "URL: http://192.168.88.142:8888/"
echo '=== CURRENT FILES ==='
ls -lh /tmp/live-build-v27-out/
echo '=== END ==='
"""

try:
    master_fd, slave_fd = pty.openpty()
except OSError as e:
    print(f"PTY open failed: {e}")
    sys.exit(1)

pid = os.fork()

if pid == 0:
    try:
        os.close(master_fd)
        os.setsid()
        fcntl.ioctl(slave_fd, termios.TIOCSCTTY, 0)
        os.dup2(slave_fd, 0)
        os.dup2(slave_fd, 1)
        os.dup2(slave_fd, 2)
        if slave_fd > 2:
            os.close(slave_fd)
        os.execvp('ssh', [
            'ssh',
            '-o', 'StrictHostKeyChecking=no',
            '-o', 'UserKnownHostsFile=/dev/null',
            '-o', 'ConnectTimeout=10',
            '-tt',
            f'{USER}@{HOST}',
            cmds
        ])
    except Exception as e:
        os._exit(1)

os.close(slave_fd)
buf = b''
pw_count = 0
deadline = time.time() + 30

try:
    while time.time() < deadline:
        try:
            r, _, _ = select.select([master_fd], [], [], 1.0)
        except (select.error, OSError):
            break
        if r:
            try:
                data = os.read(master_fd, 4096)
            except OSError:
                break
            if not data:
                break
            buf += data
            sys.stdout.buffer.write(data)
            sys.stdout.buffer.flush()
        if b'assword' in buf and pw_count < 6:
            try:
                os.write(master_fd, (PASSWORD + '\n').encode())
                pw_count += 1
                time.sleep(0.5)
            except OSError:
                break
except KeyboardInterrupt:
    pass
finally:
    try:
        os.waitpid(pid, 0)
    except OSError:
        pass

print(f"\n[Password prompts: {pw_count}]")
