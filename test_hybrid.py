#!/usr/bin/env python3
"""Stress-test hybrid: sustained dd write + cold reads"""
import pty, os, fcntl, termios, time, select, base64

script = r"""#!/bin/bash
echo '=== DROP CACHES + TEST ==='
sync; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null

echo ''
echo '=== SHELL: Shmem + diskstats reads (3 samples, 1s apart) ==='
# Start sustained write in background (slower, lasts ~10s)
dd if=/dev/zero of=/tmp/test_write bs=1M count=500 conv=fsync 2>/dev/null &
WPID=$!

# Start cold reads in background (should hit disk)
find /usr/lib64 -name '*.so.*' -exec cat {} \; > /dev/null 2>&1 &
RPID=$!

for i in 1 2 3; do
    s=$(awk '/^Shmem:/ {print $2}' /proc/meminfo)
    r=$(cat /proc/diskstats 2>/dev/null | awk '!/ram|zram/{tr+=$6} END {print tr}')
    echo "Sample $i: shmem=$s KB sectors_read=$r"
    sleep 1
done

kill $WPID $RPID 2>/dev/null; wait 2>/dev/null
rm -f /tmp/test_write

echo ''
echo '=== GJS HYBRID DURING SUSTAINED WRITE ==='
sync; echo 3 > /proc/sys/vm/drop_caches 2>/dev/null
# Start a slow write (10MB/s, 3 seconds)
dd if=/dev/zero of=/tmp/test_write2 bs=1M count=30 conv=fsync 2>/dev/null &
WPID2=$!

gjs -c "
const Gio = imports.gi.Gio;
const GLib = imports.gi.GLib;
const ByteArray = imports.byteArray;
let prevRead = null, prevWrite = null;
for (let call = 0; call < 3; call++) {
    let totalReadSectors = 0;
    try {
        let file = Gio.File.new_for_path('/proc/diskstats');
        let [ok, contents] = file.load_contents(null);
        if (ok) {
            let text = ByteArray.toString(contents);
            let lines = text.split('\n');
            for (let i = 0; i < lines.length; i++) {
                let parts = lines[i].trim().split(/\s+/);
                if (parts.length < 14) continue;
                let name = parts[2];
                if (name.startsWith('ram') || name.startsWith('zram')) continue;
                totalReadSectors += parseInt(parts[5]) || 0;
            }
        }
    } catch(e) {}
    let shmemKB = 0;
    try {
        let file = Gio.File.new_for_path('/proc/meminfo');
        let [ok, contents] = file.load_contents(null);
        if (ok) {
            let text = ByteArray.toString(contents);
            let match = text.match(/^Shmem:\s+(\d+)/m);
            if (match) shmemKB = parseInt(match[1]) || 0;
        }
    } catch(e) {}
    if (prevRead !== null) {
        let readKB = Math.round((totalReadSectors - prevRead) * 512 / 1024);
        let writeKB = Math.max(0, shmemKB - prevWrite);
        print('Call ' + call + ': Read=' + readKB + ' KB/s Write=' + writeKB + ' KB/s');
    } else {
        print('Call ' + call + ': baseline');
    }
    prevRead = totalReadSectors;
    prevWrite = shmemKB;
    if (call < 2) GLib.usleep(1000000);
}
" 2>&1

kill $WPID2 2>/dev/null; wait 2>/dev/null
rm -f /tmp/test_write2
echo ''
echo '=== FINAL SHMEM ==='
grep Shmem /proc/meminfo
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
buf = b''; pw = 0; dl = time.time() + 180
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
