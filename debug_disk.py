#!/usr/bin/env python3
"""Debug DiskIndicator code vs actual diskstats"""
import pty, os, fcntl, termios, time, select, base64

script = r"""#!/bin/bash
echo '=== DISKSTATS (non-zero writes) ==='
awk '$10>0 {printf "%s read=%d write=%d\n", $3, $6, $10}' /proc/diskstats

echo ''
echo '=== DISKSTATS ALL DEVICES ==='
awk '{printf "%s reads=%s writes=%s\n", $3, $6, $10}' /proc/diskstats

echo ''
echo '=== TEST DISKINDICATOR WITH GJS (fixed) ==='
gjs -c "
const Gio = imports.gi.Gio;
const GLib = imports.gi.GLib;
const ByteArray = imports.byteArray;

// Simulate DiskIndicator._updateValues exactly as in extension.js
let prevRead = null;
let prevWrite = null;
let diskRead = 0, diskWrite = 0;

for (let call = 0; call < 4; call++) {
    let totalRead = 0, totalWrite = 0;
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
                if (name.startsWith('ram') || name.startsWith('zram'))
                    continue;
                let r = parseInt(parts[5]) || 0;
                let w = parseInt(parts[9]) || 0;
                totalRead += r;
                totalWrite += w;
                if (call === 1 && w > 0)
                    print('  DEV ' + name + ' read_sectors=' + r + ' write_sectors=' + w);
            }
        }
    } catch(e) { print('ERROR reading diskstats: ' + e); }

    let readKB = 0, writeKB = 0;
    if (prevRead !== null) {
        readKB = Math.round((totalRead - prevRead) * 512 / 1024);
        writeKB = Math.round((totalWrite - prevWrite) * 512 / 1024);
        let totalKB = readKB + writeKB;
        print('Call ' + call + ': Read=' + readKB + ' KB/s Write=' + writeKB + ' KB/s Total=' + totalKB + ' KB/s (totalRead=' + totalRead + ' prevRead=' + prevRead + ' totalWrite=' + totalWrite + ' prevWrite=' + prevWrite + ')');
    } else {
        print('Call ' + call + ': baseline set (totalRead=' + totalRead + ' totalWrite=' + totalWrite + ')');
    }
    prevRead = totalRead;
    prevWrite = totalWrite;
    if (call < 3) {
        GLib.usleep(1000000);
    }
}
" 2>&1

echo ''
echo '=== JOURNALCTL GNOME-SHELL ERRORS ==='
journalctl -u gdm --since '5 min ago' 2>/dev/null | grep -i -E 'error|disk|exception|warn' | tail -20 || echo 'No journalctl'
echo ''
echo '=== /var/log/messages GNOME-SHELL ==='
grep -i -E 'gnome-shell|disk|error.*extension' /var/log/messages 2>/dev/null | tail -20 || echo 'No messages'
"""

b64 = base64.b64encode(script.encode()).decode()
cmd = f"echo '{b64}' | base64 -d | sudo bash"

master_fd, slave_fd = pty.openpty()
pid = os.fork()
if pid == 0:
    os.close(master_fd)
    os.setsid()
    fcntl.ioctl(slave_fd, termios.TIOCSCTTY, 0)
    os.dup2(slave_fd, 0); os.dup2(slave_fd, 1); os.dup2(slave_fd, 2)
    os.close(slave_fd)
    os.execvp('ssh', ['ssh', '-o', 'StrictHostKeyChecking=no', '-o', 'UserKnownHostsFile=/dev/null', '-tt', 'liveuser@192.168.88.141', cmd])

os.close(slave_fd)
buf = b''; pw = 0; dl = time.time() + 45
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
